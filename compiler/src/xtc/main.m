#import <Foundation/Foundation.h>
#if defined(__APPLE__)
#include <mach-o/dyld.h>
#else
#include <unistd.h>
#endif
#import "XTMachOToElfArm64.h"
#import "XTRegexCompat.h"
// getpid — implicit via Foundation on macOS, explicit under GNUstep, and spelled
// _getpid in <process.h> on Windows.
#if defined(_WIN32)
#  include <process.h>
#  define getpid _getpid
#else
#  include <unistd.h>
#  include <signal.h>
#  include <errno.h>
#  include <string.h>
#  include <sys/wait.h>
#endif
#import "XTCommandLineOptions.h"
#import "XTApkWriter.h"
#import "XTElfWriter.h"
#import "XTApkSign.h"
#import "XTCrypto.h"
#import "XTMemoryModel.h"
#import "ir/XTIRElemKind.h"
#import "XTArm64Link.h"

/****************************************************************************\
|* A per-invocation temp DIRECTORY, so the files inside it can have stable
|* BASENAMES.
|*
|* This matters because a temp file's basename can end up inside the artefact:
|* gcc/gas record a compiled source as an STT_FILE symbol in .symtab, so a stub
|* named `xtc-arm9-pic-stub-<pid>.c` made every .so we emit differ from build to
|* build. Uniqueness has to live SOMEWHERE, but it belongs in the directory (which
|* nothing records) rather than the filename (which does).
\****************************************************************************/
static NSString *xtcTempDirPath = nil;

// The symbols an assembly text marks `.globl`, in order: each line that is
// optional white space, `.globl`, white space and a name, as the pattern
// (?m)^\s*\.globl\s+(\S+) reads it. A line scan, not NSRegularExpression:
// GNUstep's stopped partway through a library's tens of megabytes, so a Linux
// build of the driver left most of a big library's API unexported.
static NSArray<NSString *> *globlNames(NSString *text) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSData *d = [text dataUsingEncoding:NSUTF8StringEncoding];
    const char *b = (const char *)d.bytes;
    NSUInteger n = d.length, i = 0;
    while (i < n) {
        NSUInteger e = i;
        while (e < n && b[e] != '\n') e++;
        NSUInteger k = i;
        while (k < e && (b[k] == ' ' || b[k] == '\t' || b[k] == '\r' || b[k] == '\f' || b[k] == '\v')) k++;
        if (e - k > 6 && memcmp(b + k, ".globl", 6) == 0 && (b[k + 6] == ' ' || b[k + 6] == '\t')) {
            k += 6;
            while (k < e && (b[k] == ' ' || b[k] == '\t' || b[k] == '\f' || b[k] == '\v')) k++;
            NSUInteger s0 = k;
            while (k < e && b[k] != ' ' && b[k] != '\t' && b[k] != '\r' && b[k] != '\f' && b[k] != '\v') k++;
            if (k > s0)
                [names addObject:[[NSString alloc] initWithBytes:b + s0 length:k - s0 encoding:NSUTF8StringEncoding]];
        }
        i = e + 1;
    }
    return names;
}

// The scratch directory is this process's alone (its name is unique), so it
// goes when the process does. Left behind, every run's stayed: 21 GB of them
// on a Linux gate host, whose /tmp is a RAM disk.
// -v keeps it, with everything in it, and says where.
static BOOL xtcKeepTempDir = NO;
static void xtcRemoveTempDir(void) {
    if (!xtcTempDirPath)
        return;
    if (xtcKeepTempDir) {
        fprintf(stderr, "xcc: temporary files kept in '%s'\n", xtcTempDirPath.UTF8String);
        return;
    }
    [[NSFileManager defaultManager] removeItemAtPath:xtcTempDirPath error:NULL];
}

// The child tool running now (xcc-fe, a code generator, the linker), or 0.
static volatile pid_t xtcChildPid = 0;

// A signal that ends the process skips atexit, so a run stopped by Ctrl-C, a
// job's timeout or a gate's kill left its directory behind (a compile of the
// compiler leaves 300 MB there). On SIGINT, SIGTERM and SIGHUP the running
// child is stopped too, the directory goes, and the signal is raised again
// with its default action, so the exit status still says how the run ended.
// The handler makes only async-signal-safe calls (kill, fork, execv, waitpid,
// signal, raise): the removal is `rm -rf` in a child, on a path made before
// any signal could come. A signal ignored when we started (nohup) stays
// ignored.
#if !defined(_WIN32)
static NSString *xtcTempRoot(void);
static char xtcTempDirC[4096];
static volatile sig_atomic_t xtcTempDirSafe = 0;   // xtcTempDirC is ours to remove
static void xtcOnSignal(int sig) {
    pid_t child = xtcChildPid;
    if (child > 0)
        kill(child, sig);
    if (xtcTempDirSafe && !xtcKeepTempDir) {
        pid_t rm = fork();
        if (rm == 0) {
            char *const argv[] = { "rm", "-rf", xtcTempDirC, NULL };
            execv("/bin/rm", argv);
            _exit(127);
        }
        if (rm > 0) {
            int st;
            while (waitpid(rm, &st, 0) < 0 && errno == EINTR) {}
        }
    }
    signal(sig, SIG_DFL);
    raise(sig);
}
static void xtcCleanOnSignals(NSString *dir) {
    // The handler removes only this run's own directory: an `xtc-…` entry
    // directly under the temporary root, checked here, once, so the handler
    // reads a flag and never a bare, empty or other path.
    const char *d = dir.fileSystemRepresentation;
    NSString *leaf = dir.lastPathComponent;
    NSString *parent = dir.stringByDeletingLastPathComponent;
    NSString *root = xtcTempRoot();
    while (root.length > 1 && [root hasSuffix:@"/"])
        root = [root substringToIndex:root.length - 1];
    BOOL ours = d && strlen(d) > 1 && strlen(d) < sizeof xtcTempDirC
        && [leaf hasPrefix:@"xtc-"] && leaf.length > 4
        && parent.length > 1 && [parent isEqualToString:root];
    if (ours) {
        strcpy(xtcTempDirC, d);
        xtcTempDirSafe = 1;
    }
    static const int sigs[] = { SIGINT, SIGTERM, SIGHUP };
    for (int i = 0; i < 3; i++) {
        struct sigaction old, sa;
        if (sigaction(sigs[i], NULL, &old) == 0 && old.sa_handler == SIG_IGN)
            continue;
        memset(&sa, 0, sizeof sa);
        sa.sa_handler = xtcOnSignal;
        sigemptyset(&sa.sa_mask);
        sigaction(sigs[i], &sa, NULL);
    }
}
#endif

// Where scratch directories go: $TMPDIR when it is set, as the port's
// External.tempDir has it, else the system's. NSTemporaryDirectory alone
// ignores $TMPDIR on macOS (it answers the per-user directory), so a test
// giving a run a private $TMPDIR could not see what it left.
static NSString *xtcTempRoot(void) {
    const char *t = getenv("TMPDIR");
    if (t && t[0])
        return [NSString stringWithUTF8String:t];
    return NSTemporaryDirectory();
}

static NSString *xtcTempDir(void) {
    static NSString *dir = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // globallyUniqueString is portable (macOS / GNUstep / Windows) and
        // already carries the pid plus a unique counter — no arc4random (absent
        // on Windows) needed.
        NSString *t = [xtcTempRoot() stringByAppendingPathComponent:
            [@"xtc-" stringByAppendingString:
                [[NSProcessInfo processInfo] globallyUniqueString]]];
        [[NSFileManager defaultManager] createDirectoryAtPath:t
                                  withIntermediateDirectories:YES
                                                   attributes:nil error:NULL];
        dir = t;
        xtcTempDirPath = t;
        atexit(xtcRemoveTempDir);
#if !defined(_WIN32)
        xtcCleanOnSignals(t);
#endif
    });
    return dir;
}

/****************************************************************************\
|* xtc compiler entry point. Parses command-line options, optionally dumps
|* the memory layout, then drives the full compilation pipeline.
|* @param argc  Argument count.
|* @param argv  Argument vector.
|* @return  0 on success, 1 on error.
\****************************************************************************/
#ifndef XTC_VERSION
#define XTC_VERSION "0.0"
#endif
// Generated by the Makefile's $(BUILD_ID_H) rule. Guarded so a build outside
// that rule (or from a tarball with no git) still compiles and says so.
#if __has_include("build-id.h")
#  include "build-id.h"
#endif
#ifndef XTC_BUILD_ID
#  define XTC_BUILD_ID "unknown"
#endif
#ifndef XTC_BUILD_DATE
#  define XTC_BUILD_DATE "unknown"
#endif

// Find a sibling tool (xtc-fe / xtcg-<arch>) next to argv[0]. Falls back to
// looking on $PATH. Returns the resolved absolute path, or nil if missing.
// NSTask's -launch THROWS an NSException when launchPath is missing or is not
// executable. xtc must not depend on exceptions — the language has none, so
// every one of these has to become a checked failure before the compiler can be
// translated to xtc (private:docs/Design/exceptions-and-defer.md, E3).
//
// Pre-flighting the path catches the real failure — the tool is not installed —
// without an exception handler. The residual race (removed between the check and
// the spawn) is not worth an exception handler: it would abort the compile
// either way, and a missing-tool diagnostic is what the user needs.
//
// isExecutableFileAtPath: is unreliable on Windows, so a plain existence test
// backs it up, exactly as resolveSiblingTool does.
static BOOL canLaunchTool(NSString *exe) {
    if (exe.length == 0) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    return [fm isExecutableFileAtPath:exe] || [fm fileExistsAtPath:exe];
}

static NSString *resolveSiblingTool(const char *argv0, NSString *name) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *exe = [NSString stringWithUTF8String:argv0];
    NSString *dir = [exe stringByDeletingLastPathComponent];
    // On Windows the sibling tools carry a `.exe` suffix; try it first, then the
    // bare name (macOS/Linux). isExecutableFileAtPath is unreliable on Windows —
    // a plain file test is what matters there.
    for (NSString *n in @[[name stringByAppendingString:@".exe"], name]) {
        NSString *candidate = [dir stringByAppendingPathComponent:n];
        if ([fm isExecutableFileAtPath:candidate] || [fm fileExistsAtPath:candidate])
            return candidate;
    }
#if defined(_WIN32)
    return nil;   // no `which` on Windows; a sibling that isn't beside us is absent
#else
    // Resolve via /usr/bin/which as a fallback.
    NSTask *t = [[NSTask alloc] init];
    t.launchPath = @"/usr/bin/which";
    t.arguments = @[name];
    NSPipe *p = [NSPipe pipe];
    t.standardOutput = p;
    t.standardError = [NSPipe pipe];
    if (!canLaunchTool(t.launchPath)) return nil;
    [t launch];
    [t waitUntilExit];
    if (t.terminationStatus != 0) return nil;
    NSData *d = [p.fileHandleForReading readDataToEndOfFile];
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
#endif
}

// Spawn a child process and return its STDOUT, or nil if it could not be
// launched or exited non-zero. Used where a tool's output is the answer rather
// than a side effect (`nm` over a set of objects).
static NSString *runChildCapturingOutput(NSString *exe, NSArray<NSString *> *args) {
    NSTask *t = [[NSTask alloc] init];
    t.launchPath = exe;
    t.arguments = args;
    NSPipe *p = [NSPipe pipe];
    t.standardOutput = p;
    t.standardError = [NSPipe pipe];
    if (!canLaunchTool(exe)) return nil;
    @try { [t launch]; } @catch (NSException *e) { return nil; }
    NSData *d = [p.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    if (t.terminationStatus != 0) return nil;
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

// Spawn a child process and wait for it. Streams its stdout/stderr to ours.
// Returns the child's exit status, or -1 if the launch failed.
static int runChildIn(NSString *exe, NSArray<NSString *> *args,
                      NSString *_Nullable cwd) {
    NSTask *t = [[NSTask alloc] init];
    t.launchPath = exe;
    t.arguments = args;
    if (cwd) t.currentDirectoryPath = cwd;
    if (!canLaunchTool(exe)) {
        fprintf(stderr, "xcc: cannot launch '%s': not found or not executable\n",
                exe.UTF8String);
        return -1;
    }
    [t launch];
    xtcChildPid = t.processIdentifier;
    [t waitUntilExit];
    xtcChildPid = 0;
    return t.terminationStatus;
}

static int runChild(NSString *exe, NSArray<NSString *> *args) {
    return runChildIn(exe, args, nil);
}

// Resolve the support tree. The search itself lives in XTCommandLineOptions so
// the driver and every subprocess it spawns agree on which tree is
// authoritative; the extra candidates here are the ones only a bundled layout
// needs (a `resources` subdir, and two levels up from the binary).
// A -c sidecar: written when there is text, removed when there is none.
// NO, with the error said, when either fails.
static BOOL writeSidecar(NSString *path, NSString *_Nullable text) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (text.length) {
        if ([text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL])
            return YES;
        fprintf(stderr, "xcc: error: cannot write '%s'\n", path.UTF8String);
        return NO;
    }
    if ([fm fileExistsAtPath:path] && ![fm removeItemAtPath:path error:NULL]) {
        fprintf(stderr, "xcc: error: cannot remove the stale '%s'\n", path.UTF8String);
        return NO;
    }
    return YES;
}

// The class-layout id (#1572) a wasm32 library's interface records: the
// "abi" of the JSON in its `xtc.iface` custom section, or nil. Only the
// section headers are walked (id, LEB128 size; a custom section's name).
// As the port's IfaceImport.abiOf.
static uint32_t wasmLeb(const uint8_t *p, NSUInteger n, NSUInteger *at) {
    uint32_t v = 0; unsigned sh = 0;
    while (*at < n) {
        uint8_t b = p[(*at)++];
        v |= (uint32_t)(b & 0x7F) << sh;
        if (!(b & 0x80)) break;
        sh += 7;
    }
    return v;
}
static NSString *wasmIfaceAbi(NSString *path) {
    NSData *d = [NSData dataWithContentsOfFile:path];
    const uint8_t *p = d.bytes;
    NSUInteger n = d.length, at = 8;
    if (n < 8 || memcmp(p, "\0asm", 4)) return nil;
    while (at < n) {
        uint8_t sid = p[at++];
        uint32_t size = wasmLeb(p, n, &at);
        NSUInteger end = at + size;
        if (end > n) return nil;
        if (sid == 0) {
            NSUInteger q = at;
            uint32_t nl = wasmLeb(p, n, &q);
            if (q + nl <= end && nl == 9 && !memcmp(p + q, "xtc.iface", 9)) {
                NSData *body = [d subdataWithRange:NSMakeRange(q + nl, end - q - nl)];
                id root = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
                id abi = [root isKindOfClass:[NSDictionary class]] ? root[@"abi"] : nil;
                return [abi isKindOfClass:[NSString class]] && [abi length] ? abi : nil;
            }
        }
        at = end;
    }
    return nil;
}

static NSString *resolveSupportRoot(const char *argv0, XTCommandLineOptions *opts) {
    NSString *r = [XTCommandLineOptions resolveSupportRoot:opts.xtcHome];
    if (r) return r;
    NSString *bin = [[NSString stringWithUTF8String:argv0] stringByDeletingLastPathComponent];
    for (NSString *base in @[[bin stringByAppendingPathComponent:@"resources"],
                             [bin stringByAppendingPathComponent:@"../.."]]) {
        NSString *s = [XTCommandLineOptions supportRootForHome:base];
        if (s) return s;
    }
    return nil;
}

// libRuntime (owner, 2026-11-03), as the port's resolveRuntimeLib: the
// target's prebuilt library at <support>/runtime-lib/<row>/libRuntime.<ext>,
// when one is built and wanted (not --no-runtime-lib or XCC_NO_RUNTIME_LIB=1,
// not -static, not the build of libRuntime itself). Absolute: the runpath and
// LC_RPATH are read wherever the program runs. nil = none.
static NSArray<NSString *> *appendLinkerFlags(XTCommandLineOptions *opts, BOOL directLd);
// Whether an object or archive names a symbol of xcc's runtime (`_xtc_`, or
// `__xt_`): an xcc -c object always does, a C or Objective-C one never does.
// The bytes are searched: a string holding the text only keeps the runtime
// the image's own. A file that cannot be read counts as one that names it.
// As the port's.
static BOOL namesRuntime(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return YES;
    const unsigned char *b = data.bytes;
    for (NSUInteger i = 0; i + 5 <= data.length; i++) {
        if (b[i] != '_') continue;
        if (!memcmp(b + i + 1, "xtc_", 4) || !memcmp(b + i + 1, "_xt_", 4)) return YES;
    }
    return NO;
}
// Whether a shared library the link names (-l, or a path) is an xc one: it
// depends on libRuntime. As the port's linksXcLibrary.
static BOOL linksXcLibrary(XTCommandLineOptions *opts) {
    NSData *tag = [@"libRuntime." dataUsingEncoding:NSUTF8StringEncoding];
    for (NSString *t in appendLinkerFlags(opts, YES)) {
        NSMutableArray<NSString *> *cands = [NSMutableArray array];
        if ([t hasPrefix:@"-l"]) {
            NSString *stem = [t substringFromIndex:2];
            for (NSString *dir in opts.libraryPaths)
                for (NSString *ext in @[@"dylib", @"so", @"dll"])
                    [cands addObject:[NSString stringWithFormat:@"%@/lib%@.%@", dir, stem, ext]];
        } else if ([t hasSuffix:@".dylib"] || [t hasSuffix:@".dll"] || [t hasSuffix:@".so"] || [t containsString:@".so."]) {
            [cands addObject:t];
        }
        for (NSString *f in cands) {
            NSData *d = [NSData dataWithContentsOfFile:f];
            if (d && [d rangeOfData:tag options:0 range:NSMakeRange(0, d.length)].location != NSNotFound) return YES;
        }
    }
    return NO;
}
// win64 (#1642, B): a library always takes libRuntime.dll, a program only
// when it links an xc library, so one that links none stays a standalone
// .exe. One that names such a library for the link takes it at once; one
// that imports it (#use <X>) has it pending until the front end says so. An
// object (-c) keeps its own. As the port.
static BOOL gWin64RuntimeTaken;
static BOOL win64RuntimePending(XTCommandLineOptions *opts) {
    return opts.useWin64Backend && !opts.emitLib && !gWin64RuntimeTaken && !linksXcLibrary(opts);
}
static NSString *runtimeLibFile(const char *argv0, XTCommandLineOptions *opts) {
    XTTarget *row = opts.effectiveTarget;
    if (opts.emitRuntime || opts.noRuntimeLib || opts.staticLink || !row) return nil;
    // An image that links an xcc object or archive keeps the runtime its own:
    // an xcc -c object reads the canary guard and the runtime's data directly,
    // which the rewrite of the program's text cannot reach. One that names
    // none of the runtime's symbols (a C or Objective-C shim) does not decide
    // it (#453). As the port.
    for (NSString *t in appendLinkerFlags(opts, YES))
        if (([t hasSuffix:@".o"] || [t hasSuffix:@".a"]) && namesRuntime(t)) return nil;
    // An x86-64 -c object is compiled without it: it carries the classes it
    // uses, so the dynamic and the -static object link can both take it. As
    // the port.
    if (opts.compileOnly && opts.useX86_64Backend) return nil;
    // A win64 object (-c) keeps its own, as its object link does (#1642). As
    // the port.
    if (opts.compileOnly && opts.useWin64Backend && !opts.emitLib) return nil;
    // An android image the NDK links (--no-self-host) keeps the runtime its own:
    // lld cannot read the DT_NEEDED entries of an ELF image xcc wrote (#1642).
    // As the port.
    if ([row.os isEqualToString:@"android"] && opts.noSelfHost) return nil;
    // …and so does a C program: its xc half is linked as an object, with clang's.
    if ([opts.inputFiles.firstObject hasSuffix:@".c"]) return nil;
    const char *e = getenv("XCC_NO_RUNTIME_LIB");
    if (e && !strcmp(e, "1")) return nil;
    NSString *support = resolveSupportRoot(argv0, opts);
    if (!support) return nil;
    if (!support.isAbsolutePath)
        support = [[[NSFileManager defaultManager] currentDirectoryPath] stringByAppendingPathComponent:support];
    NSString *lib = [row runtimeLibInSupport:support];
    if (lib && win64RuntimePending(opts)) return nil;
    return lib;
}
// The libRuntime a win64 program has pending (#1642, B): taken by the front
// end, which starts again, at the first xc library the program imports.
// nil when the program takes it already, or keeps its own.
static NSString *pendingRuntimeLibFile(const char *argv0, XTCommandLineOptions *opts) {
    if (!win64RuntimePending(opts) || opts.compileOnly) return nil;
    gWin64RuntimeTaken = YES;
    NSString *lib = runtimeLibFile(argv0, opts);
    gWin64RuntimeTaken = NO;
    return lib;
}

// One runtime per process (#1642), as the port's oneRuntimeWithLibraries: an
// image that links an xc library must use the library's runtime, libRuntime.
// A class instance's weak references are listed in a table of the runtime
// that registered them, so with a copy of its own, an object freed on one side
// left the other side's weak references to it set. The rows whose programs
// share libRuntime.
static BOOL rowSharesRuntime(XTTarget *row) {
    return row && ([row.os isEqualToString:@"macos"] || [row.os isEqualToString:@"linux"]
                   || [row.os isEqualToString:@"android"] || [row.os isEqualToString:@"windows"]);
}
// Why this image carries its own runtime: what runtimeLibFile went by.
static NSString *ownRuntimeReason(XTCommandLineOptions *opts) {
    if (opts.noRuntimeLib) return @"--no-runtime-lib";
    const char *e = getenv("XCC_NO_RUNTIME_LIB");
    if (e && !strcmp(e, "1")) return @"XCC_NO_RUNTIME_LIB=1";
    if (opts.staticLink) return @"-static";
    if ([opts.effectiveTarget.os isEqualToString:@"android"] && opts.noSelfHost) return @"--no-self-host";
    for (NSString *t in appendLinkerFlags(opts, YES))
        if (([t hasSuffix:@".o"] || [t hasSuffix:@".a"]) && namesRuntime(t))
            return @"it links xcc objects, which carry the runtime they read";
    return [NSString stringWithFormat:@"this xcc has no libRuntime for %@", opts.effectiveTarget.name];
}
// Whether a library is one xcc built: it carries an interface section (the
// port's IfaceImport: `__iface` in Mach-O, `.xtc.iface` in ELF, `xtciface` in
// PE, `xtc.iface` in wasm), whose name is found among its bytes.
static BOOL isXcLibrary(NSString *path) {
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (!d) return NO;
    static const char macho[16] = "__iface";
    NSArray<NSData *> *marks = @[[NSData dataWithBytes:macho length:16],
                                 [NSData dataWithBytes:".xtc.iface" length:11],
                                 [NSData dataWithBytes:"xtciface" length:8],
                                 [NSData dataWithBytes:"xtc.iface" length:9]];
    for (NSData *m in marks)
        if ([d rangeOfData:m options:0 range:NSMakeRange(0, d.length)].location != NSNotFound) return YES;
    return NO;
}
// NO after the error is printed: an image (a program or a library, not -c)
// links an xc library while the two would not share one runtime.
static BOOL oneRuntimeWithLibraries(const char *argv0, XTCommandLineOptions *opts,
                                    NSArray<NSString *> *neededLibs) {
    if (opts.compileOnly || opts.emitRuntime || opts.emitIface || !rowSharesRuntime(opts.effectiveTarget)) return YES;
    // Assembly out (-S, an output named .s or .asm): no image is linked. As the port.
    if ([opts.outputPath hasSuffix:@".s"] || [opts.outputPath hasSuffix:@".asm"]) return YES;
    NSString *rt = runtimeLibFile(argv0, opts);
    NSData *tag = [@"libRuntime." dataUsingEncoding:NSUTF8StringEncoding];
    for (NSString *lib in neededLibs) {
        // A shared library xcc built: one with a runtime (not an archive, an
        // import library or a bare interface). As the port.
        NSString *lower = lib.lastPathComponent.lowercaseString;
        BOOL shared = [lower hasSuffix:@".dylib"] || [lower hasSuffix:@".so"] || [lower hasSuffix:@".dll"];
        if (!shared || [lib hasPrefix:@"framework:"] || [lib.lastPathComponent hasPrefix:@"libRuntime"]
            || !isXcLibrary(lib))
            continue;
        if (!rt) {
            fprintf(stderr, "xcc: error: %s is an xc library, and a program that links one must share its "
                            "runtime (libRuntime), but this build has a runtime of its own (%s)\n",
                    lib.lastPathComponent.UTF8String, ownRuntimeReason(opts).UTF8String);
            return NO;
        }
        NSData *d = [NSData dataWithContentsOfFile:lib];
        if (!d || [d rangeOfData:tag options:0 range:NSMakeRange(0, d.length)].location == NSNotFound) {
            fprintf(stderr, "xcc: error: %s is an xc library built with a runtime of its own, "
                            "which a program cannot share: rebuild it with this xcc\n", lib.lastPathComponent.UTF8String);
            return NO;
        }
    }
    return YES;
}

// The stack canary's guard word and the glibc crt's argc/argv are the
// runtime's: an image that takes libRuntime reaches them through the GOT.
// The same rewrites as the port's (guardThroughGot, in XTArm64Link.h,
// guardThroughGotX86, crtArgsThroughGot), and libRuntime exports what it
// otherwise hides.
static NSString *guardThroughGotX86(NSString *prog) {
    NSString *a = [prog stringByReplacingOccurrencesOfString:@"\tmov\tr11, qword ptr [rip + __xt_stack_guard]\n"
                                                  withString:@"\tmov\tr11, qword ptr [rip + __xt_stack_guard@GOTPCREL]\n\tmov\tr11, qword ptr [r11]\n"];
    return [a stringByReplacingOccurrencesOfString:@"\tmov\tr11, qword ptr [rbp-8]\n\tcmp\tr11, qword ptr [rip + __xt_stack_guard]\n"
                                        withString:@"\tmov\tr10, qword ptr [rip + __xt_stack_guard@GOTPCREL]\n\tmov\tr11, qword ptr [rbp-8]\n\tcmp\tr11, qword ptr [r10]\n"];
}
// …and on win64, from libRuntime.dll's import-table slot (#1642): PE has no
// GOT, and the in-house link rewrites only a `lea` of an import. As the
// port's guardThroughImpX86.
static NSString *guardThroughImpX86(NSString *prog) {
    NSString *a = [prog stringByReplacingOccurrencesOfString:@"\tmov\tr11, qword ptr [rip + __xt_stack_guard]\n"
                                                  withString:@"\tmov\tr11, qword ptr [rip + __imp___xt_stack_guard]\n\tmov\tr11, qword ptr [r11]\n"];
    return [a stringByReplacingOccurrencesOfString:@"\tmov\tr11, qword ptr [rbp-8]\n\tcmp\tr11, qword ptr [rip + __xt_stack_guard]\n"
                                        withString:@"\tmov\tr10, qword ptr [rip + __imp___xt_stack_guard]\n\tmov\tr11, qword ptr [rbp-8]\n\tcmp\tr11, qword ptr [r10]\n"];
}
static NSString *crtArgsThroughGot(NSString *crt) {
    NSString *a = [crt stringByReplacingOccurrencesOfString:@"\tmov\t[rip + _xt_saved_argc], edi"
                                                 withString:@"\tmov\trax, [rip + _xt_saved_argc@GOTPCREL]\n\tmov\t[rax], edi"];
    return [a stringByReplacingOccurrencesOfString:@"\tmov\t[rip + _xt_saved_argv], rsi"
                                        withString:@"\tmov\trax, [rip + _xt_saved_argv@GOTPCREL]\n\tmov\t[rax], rsi"];
}
// The --xc-* options (#148): a program with a par block (its assembly names
// Par$run) links rt-xcargs.c's filter, called from the crt before the runtime
// keeps argc and argv. The same signal and the same crt text as the port's
// (xcArgsWanted, crtWithXcArgs), so the two compilers link the same program.
static BOOL xcArgsWanted(XTCommandLineOptions *opts, NSString *_Nullable prog) {
    if (opts.noXcArgs || opts.emitLib || opts.emitRuntime || !prog) return NO;
    NSString *run = @"Par$run";
    NSUInteger from = 0, len = prog.length;
    while (from < len) {
        NSRange r = [prog rangeOfString:run options:NSLiteralSearch range:NSMakeRange(from, len - from)];
        if (r.location == NSNotFound) return NO;
        NSUInteger e = NSMaxRange(r);
        unichar c = e < len ? [prog characterAtIndex:e] : ' ';
        BOOL ident = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '$';
        if (!ident) return YES;
        from = e;
    }
    return NO;
}
static NSString *crtWithXcArgs(NSString *crt) {
    if ([crt containsString:@"    bl __xt_set_args\n"])
        return [crt stringByReplacingOccurrencesOfString:@"    bl __xt_set_args\n"
            withString:@"    bl __xt_xcargs                     // the --xc-* options out\n"
                        "    str x0, [sp, #16]                   // the count they leave\n"
                        "    ldp x0, x1, [sp, #16]\n"
                        "    bl __xt_set_args\n"];
    if ([crt containsString:@"    bl _xt_set_args\n"])
        return [crt stringByReplacingOccurrencesOfString:@"    bl _xt_set_args\n"
            withString:@"    bl _xt_xcargs                      // the --xc-* options out\n"
                        "    str x0, [sp, #16]                   // the count they leave\n"
                        "    ldp x0, x1, [sp, #16]\n"
                        "    bl _xt_set_args\n"];
    if ([crt containsString:@"\tcall\t_xt_argv_table"])   // Windows
        return [crt stringByReplacingOccurrencesOfString:@"\tcall\t_xt_stack_guard_init\n"
            withString:@"\tcall\t_xt_stack_guard_init\n"
                        "\tcall\t_xt_xcargs\t\t# the --xc-* options out of the command line\n"];
    return [crt stringByReplacingOccurrencesOfString:@"\tcall\t_xt_stack_guard_init\n"
        withString:@"\tcall\t_xt_stack_guard_init\n"
                    "\tmov\tedi, r12d\t\t# the --xc-* options out\n"
                    "\tmov\trsi, r13\n"
                    "\tcall\t_xt_xcargs\n"
                    "\tmov\tr12d, eax\t\t# the count they leave, for main\n"
                    "\tmov\tedi, eax\n"
                    "\tmov\t[rip + _xt_saved_argc], edi\n"];
}
// An arm64 crt with the call and the filter after it, as one text (the port's
// crtArm64WithXcArgs); nil when the filter is missing from the support tree.
static NSString *_Nullable crtArm64WithXcArgs(NSString *support, NSString *crtText, NSString *crtName) {
    NSString *xa = [NSString stringWithContentsOfFile:[support stringByAppendingPathComponent:
                        [crtName isEqualToString:@"crt-macos.s"] ? @"arm64/runtime/xcargs-macos.s" : @"arm64/runtime/xcargs-elf.s"]
                                             encoding:NSUTF8StringEncoding error:NULL];
    if (!xa) {
        fprintf(stderr, "xcc: error: cannot read the --xc-* options' runtime from the support tree\n");
        return nil;
    }
    return [NSString stringWithFormat:@"%@\n%@", crtWithXcArgs(crtText), xa];
}
static NSString *runtimeForLibRuntime(NSString *rt) {
    NSString *a = [rt stringByReplacingOccurrencesOfString:@".private_extern\t___xt_stack_guard" withString:@".globl\t___xt_stack_guard"];
    a = [a stringByReplacingOccurrencesOfString:@"\t.hidden\t__xt_stack_guard" withString:@"\t.globl\t__xt_stack_guard"];
    // …and the FEAT_DIT byte a `:constantTime` function tests (#1040). As the port.
    a = [a stringByReplacingOccurrencesOfString:@".private_extern\t___xt_has_dit" withString:@".globl\t___xt_has_dit"];
    return [a stringByReplacingOccurrencesOfString:@"\t.hidden\t__xt_has_dit" withString:@"\t.globl\t__xt_has_dit"];
}

// Rename the xtc entry `_main` → `_xt_main` so the C stub owns the real `main`
// (a clean `int` exit status). Word-bounded so inner labels
// (`L_main__bb_entry`) stay put.
static NSString *renameMainSymbol(NSString *asmText) {
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"\\b_main\\b" options:0 error:NULL];
    return XTRegexReplace(re, asmText, @"_xt_main");
}

// The arm9 analogue. The XTOS loader looks up `_app_entry`, then `main`, and
// calls it as `main(argc, argv)` — so the C stub owns `main`, records the two
// arguments an xtc `main(void)` cannot see, and calls the renamed xtc entry.
// (The host does this with a constructor; the loader has no such protocol.)
//
// Line-wise and skipping string data, because unlike the Mach-O `_main` the
// ELF symbol is spelled exactly like the word a `.asciz` might contain.
//
// A word is letters, digits, `_`, `$` and `.`, as the port's isWordByte has
// it: a method named `main` (`Operation$main`) is not the entry and keeps its
// name. `\b` stopped at the `$` and renamed it on this side only.
static NSString *renameArm9MainSymbol(NSString *asmText) {
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"(?<![A-Za-z0-9_$.])main(?![A-Za-z0-9_$.])" options:0 error:NULL];
    if (!re) return asmText;
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *line in [asmText componentsSeparatedByString:@"\n"]) {
        if ([line containsString:@".ascii"] || [line containsString:@".asciz"]
            || [line containsString:@".string"]) {
            [out addObject:line];
            continue;
        }
        [out addObject:XTRegexReplace(re, line, @"xt_main")];
    }
    return [out componentsJoinedByString:@"\n"];
}

// Program-specific ARC/heap allocators for the arm9 target, synthesised from the
// `_xtc_new_<T>` symbols the generated asm references (the A32 analogue of the
// arm64 runtime). Differences from arm64: ELF symbols are BARE (the C name
// `_xtc_new_X` is the symbol — no Mach-O `_` prefix, so the asm/regex use a
// single underscore), and the object header uses 4-byte fields:
//   [stride:u32 @0][count:u32 @4][dealloc-fnptr:u32 @8][pad @12][refcount:u16 @14]
// The returned object pointer is base+16, so the refcount sits at obj-2 (matching
// the backend's ldrh/strh [obj,#-2]) and dealloc recovers base = obj-16.
// The program-independent runtime (putc/float/math/syscalls) lives in
// support/arm9/runtime/libxt.c; only these per-program allocators are generated.
static NSString *arm9StubSource(NSString *asmText, BOOL forLibrary) {
    NSMutableString *s = [NSMutableString stringWithString:
        @"#include <stdint.h>\n#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n"];
    // A program's real `main` lives here, so the two arguments the loader
    // passes can be recorded for Process.xc before the xtc entry runs. A
    // library has no entry point and gets neither.
    if (!forLibrary) {
        [s appendString:
            @"extern int xt_main(void);\n"
            "void _xt_capture_args(int,char**);\n"
            "int main(int argc, char **argv){ _xt_capture_args(argc, argv); return xt_main(); }\n"];
    }
    if (!asmText) return s;

    // `.length` of a runtime-sized heap array (private:docs/bugs/045): count from the
    // 24-byte header (u32 at payload-16, matching Runtime.xc on the device).
    if ([asmText containsString:@"_xtc_count"]) {
        [s appendString:
            @"uint32_t _xtc_count(void*o){return *(uint32_t*)((uint8_t*)o-16);}\n"];
    }
    // The class-array arena's range, empty here (#636). As the port.
    if ([asmText containsString:@"_xtc_ca_rangep"]) {
        [s appendString:@"static uint32_t xt_ca_none[2];\n__attribute__((visibility(\"hidden\"))) uint32_t* _xtc_ca_rangep = xt_ca_none;\n"];
        [s appendString:@"void _xtc_retain_ca(void*p){(void)p;abort();}\nvoid _xtc_release_ca(void*p){(void)p;abort();}\n"];
    }
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"\\b_xtc_new_([A-Za-z_][A-Za-z0-9_]*)" options:0 error:NULL];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSTextCheckingResult *m in [re matchesInString:asmText options:0
                                                  range:NSMakeRange(0, asmText.length)]) {
        NSString *suffix = [asmText substringWithRange:[m rangeAtIndex:1]];
        if ([seen containsObject:suffix]) continue;
        [seen addObject:suffix];
        if (XTIRIsPrimitiveElemName(suffix)) {
            // Primitive element array: single `count` arg, no per-element dealloc.
            // Over-allocate (count*8) — always ≥ the A32-native element size.
            [s appendFormat:
                @"void *_xtc_new_%@(unsigned long n){unsigned long b=n*8; if(b<256)b=256;"
                @"uint8_t*p=(uint8_t*)calloc(1,b+24);"
                @"if(!p){fprintf(stderr,\"xcc: out of memory (%%lu elements)\\n\",n);abort();}"
                @"*(uint32_t*)(p+0)=0x58544F42U;*(uint32_t*)(p+4)=8;*(uint32_t*)(p+8)=(uint32_t)n;"
                @"*(void(**)(void*))(p+12)=0;*(void**)(p+16)=0;*(uint16_t*)(p+22)=1;return p+24;}\n", suffix];
            continue;
        }
        BOOL hasDealloc = [asmText containsString:
            [NSString stringWithFormat:@"%@$dealloc:", suffix]];
        [s appendFormat:
            @"%@"
            @"void *_xtc_new_%@(unsigned long count,unsigned long stride){"
            @"unsigned long b=count*stride; if(b<256)b=256;"
            @"uint8_t*p=(uint8_t*)calloc(1,b+24);"
            @"if(!p){fprintf(stderr,\"xcc: out of memory (%%lu x %%lu bytes)\\n\",count,stride);abort();}"
            @"*(uint32_t*)(p+0)=0x58544F42U;*(uint32_t*)(p+4)=(uint32_t)stride;*(uint32_t*)(p+8)=(uint32_t)count;"
            @"*(void(**)(void*))(p+12)=%@;*(void**)(p+16)=0;*(uint16_t*)(p+22)=1;return p+24;}\n",
            hasDealloc ? [NSString stringWithFormat:@"extern void %@$dealloc(void*);\n", suffix] : @"",
            suffix,
            hasDealloc ? [NSString stringWithFormat:@"(void(*)(void*))&%@$dealloc", suffix] : @"0"];
    }

    // B1: the single generic class allocator. `new T` lowers to
    // `_xtc_alloc(count, stride, &T$dealloc)` (dealloc null when the class has
    // none), so one allocator serves every class — the per-class `_xtc_new_<T>`
    // above is now only emitted for primitive-element arrays. Same header layout
    // the per-class version wrote, with the dealloc fnptr taken as an argument.
    if ([asmText containsString:@"_xtc_alloc"]) {
        [s appendString:
            @"void *_xtc_alloc(unsigned long count,unsigned long stride,void(*dealloc)(void*)){"
            @"unsigned long b=count*stride; if(b<256)b=256;"
            @"uint8_t*p=(uint8_t*)calloc(1,b+24);"
            @"if(!p){fprintf(stderr,\"xcc: out of memory (%lu x %lu bytes)\\n\",count,stride);abort();}"
            @"*(uint32_t*)(p+0)=0x58544F42U;*(uint32_t*)(p+4)=(uint32_t)stride;*(uint32_t*)(p+8)=(uint32_t)count;"
            @"*(void(**)(void*))(p+12)=dealloc;*(void**)(p+16)=0;*(uint16_t*)(p+22)=1;return p+24;}\n"];
    }
    // ALWAYS on, for the three backends that can be linked as multiple modules.
    // The lazy-link gate used to ask "does MY module reference _xtc_weak_*?" — but
    // that is the wrong question. A LIBRARY can register a weak reference to an
    // object the APPLICATION allocated (`b.setAction(&obj.method)` — the slot lives
    // in the lib, the object in the app), and then the app's _xtc_dealloc, seeing no
    // weak use of its own, would free the object WITHOUT zeroing the lib's slot,
    // leaving it dangling. The only thing that knows whether an object is weakly
    // referenced is the object's own header, so every dealloc must ask it.
    //
    // The cost is one null test per dealloc (weak_head == 0 for the overwhelming
    // majority of objects) plus ~40 lines of runtime the linker keeps. On a hosted
    // target that is nothing. The 6502's gate stays as it is — it has no dynamic
    // linking, so its module IS the whole program, and there the saving is real.
    BOOL usesWeak = YES;
    if ([asmText containsString:@"_xtc_dealloc"]) {
        if (usesWeak) [s appendString:@"void _xtc_weak_zero_for(void*);\n"];
        [s appendString:@"void _xtc_dealloc(void *o){"];
        if (usesWeak) [s appendString:@"_xtc_weak_zero_for(o);"];
        [s appendString:
            @"uint8_t*base=(uint8_t*)o-24;"
            @"unsigned long stride=*(uint32_t*)(base+4);unsigned long count=*(uint32_t*)(base+8);"
            @"void(*d)(void*)=*(void(**)(void*))(base+12);"
            // Non-re-entrant: bump the refcount (u16 @ obj-2) to a high sentinel
            // before running dealloc, so a balanced retain/release inside the body
            // (the self-retain bracket a method keeps around an opaque call) can't
            // fall back to 0 and re-dispatch dealloc on the object being freed.
            @"if(d){*(unsigned short*)((uint8_t*)o-2)=0x8000u;"
            @"for(unsigned long i=0;i<count;i++)d((uint8_t*)o+i*stride);}free(base);}\n"];
    }
    if (usesWeak) {
        [s appendString:
            // Intrusive doubly-linked list — no table, no cap, no scan.
            // slot[-2]=pprev  slot[-1]=next  slot[0]=referent; head at obj-8.
            // `pprev` is the ADDRESS OF THE POINTER THAT POINTS AT THIS SLOT (the
            // Linux hlist idiom): unlink is O(1) and never needs the object — which
            // matters, because a WIDENED `^` holds a FUNCTION pointer in its
            // referent word, so recovering the object by reading *slot would
            // dereference `.text` as a header. It also makes `pprev != 0` an
            // unambiguous "am I linked?" test.
            @"#define _XT_WH(o) (*(void***)((uint8_t*)(o)-8))\n"
            @"void _xtc_weak_unregister(void **slot){"
            @"void ***pp=(void***)slot[-2]; if(!pp) return;"
            @"void **nx=(void**)slot[-1];"
            @"*pp=nx; if(nx) nx[-2]=(void*)pp;"
            @"slot[-2]=0; slot[-1]=0;}\n"
            @"void _xtc_weak_register(void **slot,void *obj){"
            @"_xtc_weak_unregister(slot);"
            @"if(!obj) return;"
            // NOT-AN-OBJECT GUARD. `obj` here is the RECV word of a `^`, and for a
            // WIDENED `^` that word is a FUNCTION POINTER, not an object. The IR
            // emits a compare against __bm_tramp_<sig> to catch that — but a .so
            // has its OWN copy of the trampoline, and the loader binds a defined
            // symbol to the module that defines it (no interposition), so a `^`
            // widened in the app and stored by the library FAILS the library's
            // compare. We would then take the app's function pointer for an object
            // and write the chain head to *(void***)(fn - N) — into .text. That is
            // a real DATA-ABORT, reproduced on the XTOS loader, not a theory.
            //
            // The magic makes the test value-based instead of address-based, so it
            // cannot be fooled by a foreign module's trampoline, a stale `^`, or
            // any other non-object. Failing it means "not one of ours" — skip.
            @"if(*(uint32_t*)((uint8_t*)obj-24)!=0x58544F42U) return;"
            @"void **nx=_XT_WH(obj);"
            @"slot[-2]=(void*)&_XT_WH(obj); slot[-1]=(void*)nx;"
            @"if(nx) nx[-2]=(void*)&slot[-1];"
            @"_XT_WH(obj)=slot;}\n"
            @"void *_xtc_weak_load(void **slot){return *slot;}\n"
            @"void _xtc_weak_zero_for(void *obj){if(!obj)return;"
            @"void **s=_XT_WH(obj);"
            @"while(s){void **nx=(void**)s[-1];"
            @"*s=0; s[-2]=0; s[-1]=0; s=nx;}"
            @"_XT_WH(obj)=0;}\n"];
    }
    // bank(type, idx) → a lazily-allocated, zeroed 12 KB region per (type, idx).
    // On the 6502 these are real bank-switched windows; on a flat target (arm9,
    // like arm64) the builtin degrades to plain backing memory so raw:u8@ round
    // trips work. Without this, `bl _xtc_bank` was an undefined symbol and the
    // loader refused to run the program.
    if ([asmText containsString:@"_xtc_bank"]) {
        [s appendString:
            @"static void *_xtc_bank_regions[3][256]={{0}};\n"
            @"void *_xtc_bank(uint8_t type,uint8_t idx){if(type>1)return 0;"
            @"if(!_xtc_bank_regions[type][idx])_xtc_bank_regions[type][idx]=calloc(1,12288);"
            @"return _xtc_bank_regions[type][idx];}\n"];
    }
    return s;
}

// Program-specific ARC/heap allocators for the x86-64 (musl, ELF) target. Like
// arm9: BARE ELF symbols (single `_`), a 16-byte object header with 4-byte fields
//   [stride:u32 @0][count:u32 @4][dealloc-fnptr:u32 @8][pad][refcount:u16 @14]
// object pointer = base+16, refcount at obj-2 (the backend's inline ARC). The host
// is 64-bit, so the dealloc fn pointer is written/read as an explicit uint32_t (a
// static non-PIE ELF lives in the low 4 GB, so 32 bits hold the code address).
static NSString *x86_64StubSource(NSString *asmText, NSString *supportRoot) {
    NSMutableString *s = [NSMutableString stringWithString:
        @"#include <stdint.h>\n#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n"];
    // Threading (private:docs/Design/threading.md Phase 2). Both toolchains that use
    // this stub have a real libc — musl on Linux, mingw on Windows — so they get
    // the same pthreads/Win32 bodies macOS does, from the same file, rather than
    // a third copy of the contract. The FREESTANDING x86-64 paths (the in-house
    // linker's static ELF and PE) have no libc and carry their own in
    // rt-freestanding.c. Included by absolute path because the stub is generated
    // into a temp directory.
    if (supportRoot.length) {
        // ABSOLUTE: the stub is compiled from a temp directory, so a support
        // root that resolved relatively ("./support", the dev-tree case) would
        // be looked up beside the stub and not found.
        NSString *root = supportRoot.isAbsolutePath ? supportRoot
            : [[[NSFileManager defaultManager] currentDirectoryPath]
                  stringByAppendingPathComponent:supportRoot];
        [s appendFormat:@"#include \"%@/generic/runtime/xt-threads.c\"\n",
                        root.stringByStandardizingPath];
    }
    if (!asmText) return s;

    // On Windows the C runtime opens stdout/stderr in TEXT mode, so a raw
    // write() of '\n' is expanded to "\r\n". xtc's Stdio emits bytes literally
    // (write(1,&b,1)), so force binary mode before main runs to keep output
    // byte-identical to the other backends. `#ifdef _WIN32` fires only when the
    // stub is compiled by the mingw toolchain (win64); the musl/Linux build
    // skips it. A constructor runs it ahead of main without touching codegen.
    [s appendString:
        @"#ifdef _WIN32\n#include <fcntl.h>\n#include <io.h>\n"
        @"__attribute__((constructor)) static void _xtc_stdio_binary(void){"
        @"_setmode(1,_O_BINARY);_setmode(2,_O_BINARY);}\n#endif\n"];

    // XG-NIB load-time factory registration on win64. The other targets emit a
    // pointer to `_xtc_nib_register` into their constructor list directly
    // (Mach-O __mod_init_func / ELF .init_array), but a hand-emitted PE
    // .CRT$XCU entry is dead-stripped by this toolchain's linker. The stub is
    // compiled by the mingw C compiler, whose `__attribute__((constructor))`
    // DOES land in the CRT's _initterm range — so run the registrar from here
    // instead, only when the program actually defines one. `#ifdef _WIN32`
    // keeps it off the Linux build (which uses .init_array).
    if ([asmText containsString:@"_xtc_nib_register"]) {
        [s appendString:
            @"#ifdef _WIN32\nextern void _xtc_nib_register(void);\n"
            @"__attribute__((constructor)) static void _xtc_nib_register_ctor(void){"
            @"_xtc_nib_register();}\n#endif\n"];
    }

    // POSIX random()/srandom() are in musl (Linux) but not mingw (Windows). The
    // Math library calls them directly for its PRNG. Provide a 31-bit LCG on
    // Windows only — the corpus's rand fixtures test value RANGES, not an exact
    // sequence, so any correct generator satisfies them.
    if ([asmText containsString:@"random"]) {
        [s appendString:
            @"#ifdef _WIN32\n"
            @"static unsigned long long _xt_rng=1ULL;\n"
            @"void srandom(unsigned s){_xt_rng=s?s:1ULL;}\n"
            @"int random(void){_xt_rng=_xt_rng*6364136223846793005ULL+1442695040888963407ULL;"
            @"return (int)((_xt_rng>>33)&0x7fffffffU);}\n"
            @"#endif\n"];
    }

    // Time primitives, same standardized names arm64's libxt.c and arm9's libxt-pic.c
    // export. Without them x86_64 had no Time.xc at all — so `#import "Time.xc"` failed
    // outright, taking `ahl` and `time_elapsed` with it, and Math came in transitively
    // through Time so anything importing Time lost Math too.
    if ([asmText containsString:@"_xt_clk_"]) {
        [s appendString:
            @"#include <time.h>\n"
            @"static double xt_clk_origin;\n"
            @"static double xt_now_secs(void){struct timespec ts;"
            @"clock_gettime(CLOCK_MONOTONIC,&ts);"
            @"return (double)ts.tv_sec+(double)ts.tv_nsec*1e-9;}\n"
            @"void _xt_clk_reset(void){xt_clk_origin=xt_now_secs();}\n"
            // microseconds since the reset; wraps after ~71 min, exactly as on arm64.
            @"uint32_t _xt_clk_ticks(void){return (uint32_t)((xt_now_secs()-xt_clk_origin)*1.0e6);}\n"
            @"void _xt_clk_delay(uint32_t jiffies){double sec=(double)jiffies/60.0;"
            @"struct timespec req;req.tv_sec=(time_t)sec;"
            @"req.tv_nsec=(long)((sec-(double)req.tv_sec)*1.0e9);"
            @"nanosleep(&req,(struct timespec *)0);}\n"];
    }
    // `.length` of a runtime-sized heap array (private:docs/bugs/045): count from the
    // 30-byte header (u32 at payload-22). Serves the musl AND mingw links.
    if ([asmText containsString:@"_xtc_count"]) {
        [s appendString:
            @"uint32_t _xtc_count(void*o){return *(uint32_t*)((uint8_t*)o-22);}\n"];
    }
    // The list lives in XTIRElemKind.h and nowhere else. Four private copies
    // had grown beside it, all missing i64/u64, which is how bug 233 reached
    // three different stub generators at once.
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"\\b_xtc_new_([A-Za-z_][A-Za-z0-9_]*)" options:0 error:NULL];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSTextCheckingResult *m in [re matchesInString:asmText options:0
                                                  range:NSMakeRange(0, asmText.length)]) {
        NSString *suffix = [asmText substringWithRange:[m rangeAtIndex:1]];
        if ([seen containsObject:suffix]) continue;
        [seen addObject:suffix];
        if (XTIRIsPrimitiveElemName(suffix)) {
            [s appendFormat:
                @"void *_xtc_new_%@(unsigned long n){unsigned long b=n*8; if(b<256)b=256;"
                @"uint8_t*p=(uint8_t*)calloc(1,b+30);*(uint32_t*)(p+0)=0x58544F42U;*(uint32_t*)(p+4)=8;*(uint32_t*)(p+8)=(uint32_t)n;"
                @"*(void**)(p+12)=0;*(void**)(p+20)=0;*(uint16_t*)(p+28)=1;return p+30;}\n", suffix];
            continue;
        }
        BOOL hasDealloc = [asmText containsString:[NSString stringWithFormat:@"%@$dealloc:", suffix]];
        [s appendFormat:
            @"%@"
            @"void *_xtc_new_%@(unsigned long count,unsigned long stride){"
            @"unsigned long b=count*stride; if(b<256)b=256;"
            @"uint8_t*p=(uint8_t*)calloc(1,b+30);*(uint32_t*)(p+0)=0x58544F42U;*(uint32_t*)(p+4)=(uint32_t)stride;*(uint32_t*)(p+8)=(uint32_t)count;"
            @"*(void(**)(void*))(p+12)=%@;*(void**)(p+20)=0;*(uint16_t*)(p+28)=1;return p+30;}\n",
            hasDealloc ? [NSString stringWithFormat:@"extern void %@$dealloc(void*);\n", suffix] : @"",
            suffix,
            hasDealloc ? [NSString stringWithFormat:@"&%@$dealloc", suffix] : @"0"];
    }
    if ([asmText containsString:@"_xtc_alloc"]) {
        [s appendString:
            @"void *_xtc_alloc(unsigned long count,unsigned long stride,void(*dealloc)(void*)){"
            @"unsigned long b=count*stride; if(b<256)b=256;"
            @"uint8_t*p=(uint8_t*)calloc(1,b+30);*(uint32_t*)(p+0)=0x58544F42U;*(uint32_t*)(p+4)=(uint32_t)stride;*(uint32_t*)(p+8)=(uint32_t)count;"
            @"*(void(**)(void*))(p+12)=dealloc;*(void**)(p+20)=0;*(uint16_t*)(p+28)=1;return p+30;}\n"];
    }
    // ALWAYS on, for the three backends that can be linked as multiple modules.
    // The lazy-link gate used to ask "does MY module reference _xtc_weak_*?" — but
    // that is the wrong question. A LIBRARY can register a weak reference to an
    // object the APPLICATION allocated (`b.setAction(&obj.method)` — the slot lives
    // in the lib, the object in the app), and then the app's _xtc_dealloc, seeing no
    // weak use of its own, would free the object WITHOUT zeroing the lib's slot,
    // leaving it dangling. The only thing that knows whether an object is weakly
    // referenced is the object's own header, so every dealloc must ask it.
    //
    // The cost is one null test per dealloc (weak_head == 0 for the overwhelming
    // majority of objects) plus ~40 lines of runtime the linker keeps. On a hosted
    // target that is nothing. The 6502's gate stays as it is — it has no dynamic
    // linking, so its module IS the whole program, and there the saving is real.
    BOOL usesWeak = YES;
    if ([asmText containsString:@"_xtc_dealloc"]) {
        if (usesWeak) [s appendString:@"void _xtc_weak_zero_for(void*);\n"];
        [s appendString:@"void _xtc_dealloc(void *o){"];
        if (usesWeak) [s appendString:@"_xtc_weak_zero_for(o);"];
        [s appendString:
            @"uint8_t*base=(uint8_t*)o-30;"
            @"unsigned long stride=*(uint32_t*)(base+4);unsigned long count=*(uint32_t*)(base+8);"
            @"void(*d)(void*)=*(void(**)(void*))(base+12);"
            // Non-re-entrant: bump the refcount (u16 @ obj-2) to a high sentinel
            // before running dealloc, so a balanced retain/release inside the body
            // (the self-retain bracket a method keeps around an opaque call) can't
            // fall back to 0 and re-dispatch dealloc on the object being freed.
            @"if(d){*(unsigned short*)((uint8_t*)o-2)=0x8000u;"
            @"for(unsigned long i=0;i<count;i++)d((uint8_t*)o+i*stride);}free(base);}\n"];
    }
    if (usesWeak) {
        [s appendString:
            // Intrusive doubly-linked list — no table, no cap, no scan.
            // slot[-2]=pprev  slot[-1]=next  slot[0]=referent; head at obj-10.
            // `pprev` is the ADDRESS OF THE POINTER THAT POINTS AT THIS SLOT (the
            // Linux hlist idiom): unlink is O(1) and never needs the object — which
            // matters, because a WIDENED `^` holds a FUNCTION pointer in its
            // referent word, so recovering the object by reading *slot would
            // dereference `.text` as a header. It also makes `pprev != 0` an
            // unambiguous "am I linked?" test.
            @"#define _XT_WH(o) (*(void***)((uint8_t*)(o)-10))\n"
            @"void _xtc_weak_unregister(void **slot){"
            @"void ***pp=(void***)slot[-2]; if(!pp) return;"
            @"void **nx=(void**)slot[-1];"
            @"*pp=nx; if(nx) nx[-2]=(void*)pp;"
            @"slot[-2]=0; slot[-1]=0;}\n"
            @"void _xtc_weak_register(void **slot,void *obj){"
            @"_xtc_weak_unregister(slot);"
            @"if(!obj) return;"
            // NOT-AN-OBJECT GUARD. `obj` here is the RECV word of a `^`, and for a
            // WIDENED `^` that word is a FUNCTION POINTER, not an object. The IR
            // emits a compare against __bm_tramp_<sig> to catch that — but a .so
            // has its OWN copy of the trampoline, and the loader binds a defined
            // symbol to the module that defines it (no interposition), so a `^`
            // widened in the app and stored by the library FAILS the library's
            // compare. We would then take the app's function pointer for an object
            // and write the chain head to *(void***)(fn - N) — into .text. That is
            // a real DATA-ABORT, reproduced on the XTOS loader, not a theory.
            //
            // The magic makes the test value-based instead of address-based, so it
            // cannot be fooled by a foreign module's trampoline, a stale `^`, or
            // any other non-object. Failing it means "not one of ours" — skip.
            @"if(*(uint32_t*)((uint8_t*)obj-30)!=0x58544F42U) return;"
            @"void **nx=_XT_WH(obj);"
            @"slot[-2]=(void*)&_XT_WH(obj); slot[-1]=(void*)nx;"
            @"if(nx) nx[-2]=(void*)&slot[-1];"
            @"_XT_WH(obj)=slot;}\n"
            @"void *_xtc_weak_load(void **slot){return *slot;}\n"
            @"void _xtc_weak_zero_for(void *obj){if(!obj)return;"
            @"void **s=_XT_WH(obj);"
            @"while(s){void **nx=(void**)s[-1];"
            @"*s=0; s[-2]=0; s[-1]=0; s=nx;}"
            @"_XT_WH(obj)=0;}\n"];
    }
    if ([asmText containsString:@"_xtc_bank"]) {
        [s appendString:
            @"static void *_xtc_bank_regions[3][256]={{0}};\n"
            @"void *_xtc_bank(uint8_t type,uint8_t idx){if(type>1)return 0;"
            @"if(!_xtc_bank_regions[type][idx])_xtc_bank_regions[type][idx]=calloc(1,12288);"
            @"return _xtc_bank_regions[type][idx];}\n"];
    }
    return s;
}

// Assemble + link an arm64 `.s` into a native executable via clang, supplying
// the host stub and libxt.c (Time/PRNG). Returns the clang exit status.
// Native-link passthrough (#6): the parsed -l / -framework / -Xlinker / -Wl
// args plus a whitespace-split $XTC_LDFLAGS, in clang command order. Lets an
// ObjC/AppKit/Cocoa xtc program link against dyld-shared-cache libraries and
// frameworks that have no importable DWARF .dylib.
// User link flags for the native link stage: `-L<dir>` for every `-L` the user
// gave (opts.libraryPaths), then the recorded linker args (-l/-framework/
// -Xlinker/-Wl,), then $XTC_LDFLAGS. `directLd` = YES when ld.lld is invoked
// DIRECTLY (the Linux path, no compiler driver): only the portable `-L`/`-l`
// requests are forwarded — the driver-only/mac idioms (-framework, -Xlinker,
// -Wl,) have no meaning to a bare ld and would make it error.
// On the DIRECT-ld path a `-Wl,a,b` wrapper is clang-speak for "pass a and b
// to the linker" — unwrap it; every other token was explicitly addressed to
// the linker (a bare `-Xlinker` argument, `-l`, `-L`, or an $XTC_LDFLAGS
// token) and passes through verbatim. These used to be silently DROPPED when
// they weren't -l/-L (blewit: -Wl,/-Xlinker/XTC_LDFLAGS never reached
// ld.lld) — a silent-degradation bug: the link succeeded without what the
// user asked for. Order is preserved throughout; lld's lazy-archive
// retention additionally makes inter-archive -l order forgiving.
static void appendLdToken(NSMutableArray<NSString *> *out, NSString *tok, BOOL directLd) {
    if (!tok.length) return;
    // `-Xlinker <arg>` is CLANG-speak for "hand <arg> to the linker", and the
    // pair is stored intact for the clang paths. A bare ld has never heard of
    // the wrapper, so on the direct path only the ARGUMENT should go: dropping
    // the wrapper here leaves the next token (its argument) to pass through
    // verbatim on the following call, which is exactly what was wanted.
    //
    // Without this, ld.lld received a literal `-Xlinker` and failed the link —
    // so `-Wl,` (which IS unwrapped, just below) was the only spelling that
    // worked on x86-64 Linux. Reported by blewit while overriding musl's
    // malloc with mimalloc, where `-Wl,` was the path that got the object in.
    if (directLd && [tok isEqualToString:@"-Xlinker"]) return;
    if (directLd && [tok hasPrefix:@"-Wl,"]) {
        for (NSString *part in
             [[tok substringFromIndex:4] componentsSeparatedByString:@","])
            if (part.length) [out addObject:part];
        return;
    }
    [out addObject:tok];
}

static NSArray<NSString *> *appendLinkerFlags(XTCommandLineOptions *opts, BOOL directLd) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *dir in opts.libraryPaths)
        [out addObject:[@"-L" stringByAppendingString:dir]];
    for (NSString *arg in opts.linkerArgs)
        appendLdToken(out, arg, directLd);
    const char *ld = getenv("XTC_LDFLAGS");
    if (ld && *ld) {
        for (NSString *tok in [@(ld) componentsSeparatedByCharactersInSet:
                               [NSCharacterSet whitespaceCharacterSet]])
            appendLdToken(out, tok, directLd);
    }
    return out;
}

// Does the user's command line ask for link inputs the in-house x86-64 linker
// cannot satisfy? It has no library search, no static archives, and no notion of
// the driver-only idioms; `-l<name>` becomes a DT_NEEDED soname at best.
// Silently dropping such a request would build a binary missing what the user
// asked for, so the caller falls back to clang instead.
//
// `-L` alone is NOT such a request: it is a search path, and the driver has
// already used it to resolve `#import <Lib>` into a concrete library path by the
// time we get here. Tripping on it would send every `#import <Lib>` build to
// clang.
// An OBJECT or ARCHIVE named through -Wl is something the in-house linker can
// take — it merges objects and pulls archive members already — so it must not
// force the fallback. That mattered for a library WRAPPING external C: the shim
// and its archive sent the whole link to clang, which bundles the C but not the
// xtc runtime, so neither path produced a complete library (#1191/#1193).
static BOOL x86LinkTokenIsFileInput(NSString *tok) {
    NSString *e = tok.pathExtension;
    return [e isEqualToString:@"o"] || [e isEqualToString:@"a"];
}

// Whether a program's link takes objects or archives besides its own module
// (-Wl,foo.o, -Xlinker libbar.a, a path in $XTC_LDFLAGS). Their code may call
// the class-name root `_xtc_class_new`, which then has to survive dead-function
// elimination although nothing in this module calls it (bug 605).
static BOOL linkJoinsObjects(XTCommandLineOptions *opts) {
    NSMutableArray<NSString *> *toks = [NSMutableArray array];
    for (NSString *arg in opts.linkerArgs) {
        if ([arg hasPrefix:@"-Wl,"])
            [toks addObjectsFromArray:[[arg substringFromIndex:4] componentsSeparatedByString:@","]];
        else [toks addObject:arg];
    }
    const char *ld = getenv("XTC_LDFLAGS");
    if (ld && *ld)
        [toks addObjectsFromArray:[@(ld) componentsSeparatedByCharactersInSet:
                                   [NSCharacterSet whitespaceCharacterSet]]];
    for (NSString *t in toks)
        if (t.length && ![t hasPrefix:@"-"] && x86LinkTokenIsFileInput(t)) return YES;
    return NO;
}

// Whether that link takes an xcc object or archive (one that names the
// runtime): the program is then numbered as a -c object is, so the two lay
// out every class's vtable alike (#654). A C or Objective-C object does not
// decide it. As the port.
static BOOL linkJoinsXcObjects(XTCommandLineOptions *opts) {
    NSMutableArray<NSString *> *toks = [NSMutableArray array];
    for (NSString *arg in opts.linkerArgs) {
        if ([arg hasPrefix:@"-Wl,"])
            [toks addObjectsFromArray:[[arg substringFromIndex:4] componentsSeparatedByString:@","]];
        else [toks addObject:arg];
    }
    const char *ld = getenv("XTC_LDFLAGS");
    if (ld && *ld)
        [toks addObjectsFromArray:[@(ld) componentsSeparatedByCharactersInSet:
                                   [NSCharacterSet whitespaceCharacterSet]]];
    for (NSString *t in toks)
        if (t.length && ![t hasPrefix:@"-"] && x86LinkTokenIsFileInput(t) && namesRuntime(t)) return YES;
    return NO;
}

// Resolve every `-l<name>` on the command line into a static archive the
// in-house x86-64 linker can pull from (finding #15). The old behaviour sent
// ANY -l to the clang fallback — which links the C library but NOT the
// in-house runtime, so a program using Stdio.printf (whose x86 build reaches
// the runtime's _xt_fmt_f) could not also link a C archive: printf XOR
// -lmbedcrypto. The in-house linker reads archives (#1170); all the driver
// ever had to do was turn the flag into a path.
//
// Search order: the -L dirs (opts + raw tokens), then the musl sysroot's lib.
// Returns YES with every -l resolved into `out` (or none present); NO — a
// shared-only library, or an ld idiom we don't speak — leaves the caller on
// the fallback exactly as before.
static BOOL dashLResolveArchives(XTCommandLineOptions *opts, NSFileManager *fm,
                                 NSArray<NSString *> *defaultDirs,
                                 NSMutableArray<NSString *> *out) {
    NSMutableArray<NSString *> *toks = [NSMutableArray array];
    for (NSString *arg in opts.linkerArgs) {
        if (!arg.length) continue;
        if ([arg hasPrefix:@"-Wl,"]) {
            for (NSString *p in [[arg substringFromIndex:4] componentsSeparatedByString:@","])
                if (p.length) [toks addObject:p];
        } else [toks addObject:arg];
    }
    const char *ld = getenv("XTC_LDFLAGS");
    if (ld && *ld)
        for (NSString *t in [@(ld) componentsSeparatedByCharactersInSet:
                             [NSCharacterSet whitespaceCharacterSet]])
            if (t.length) [toks addObject:t];
    // Pass 1: every search dir, wherever it appears relative to the -l.
    NSMutableArray<NSString *> *dirs = [opts.libraryPaths mutableCopy] ?: [NSMutableArray array];
    for (NSString *t in toks)
        if ([t hasPrefix:@"-L"] && t.length > 2) [dirs addObject:[t substringFromIndex:2]];
    [dirs addObjectsFromArray:defaultDirs];
    // Pass 2: resolve. An object or archive named DIRECTLY (-Wl,foo.o /
    // -Wl,libbar.a / a bare path in XTC_LDFLAGS) joins the link line as
    // itself — the in-house linker classifies .o (merged unconditionally)
    // vs .a (a pool) by extension. This used to `continue` with a comment
    // claiming another channel handed them over; no such channel existed on
    // this path, so every -Wl object was silently DROPPED — blewit's
    // tlsshim-musl.o defined xt_tls_read and the link still said undefined,
    // while the same -Wl objects had always reached the CLANG fallback fine,
    // which is what made it look like a per-symbol bug rather than a
    // missing-input one.
    for (NSString *t in toks) {
        if ([t hasPrefix:@"-L"]) continue;
        if (x86LinkTokenIsFileInput(t)) {
            if (![fm fileExistsAtPath:t]) return NO;   // clang may know it; we don't
            [out addObject:t];
            continue;
        }
        if ([t hasPrefix:@"-l"] && t.length > 2) {
            NSString *ar = [NSString stringWithFormat:@"lib%@.a", [t substringFromIndex:2]];
            NSString *found = nil;
            for (NSString *dir in dirs) {
                NSString *p = [dir stringByAppendingPathComponent:ar];
                if ([fm fileExistsAtPath:p]) { found = p; break; }
            }
            if (!found) return NO;
            [out addObject:found];
            continue;
        }
        return NO;
    }
    return YES;
}

// The arm64 ELF link's (android, arm64 Linux) shared libraries from the link
// line: each -l<name> found on the -L path as lib<name>.so, and each .so named
// directly, needed as an `#import <X>` is (by soname, through the runpath on
// Linux), as the port has them. Nil after saying why: a -l that is not found,
// or one that is only an archive, which this driver cannot merge.
static NSArray<NSString *> * _Nullable elfArm64LinkLibraries(XTCommandLineOptions *opts) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *toks = [NSMutableArray array];
    for (NSString *arg in opts.linkerArgs) {
        if (!arg.length) continue;
        if ([arg hasPrefix:@"-Wl,"]) {
            for (NSString *p in [[arg substringFromIndex:4] componentsSeparatedByString:@","])
                if (p.length) [toks addObject:p];
        } else [toks addObject:arg];
    }
    NSMutableArray<NSString *> *dirs = [opts.libraryPaths mutableCopy] ?: [NSMutableArray array];
    for (NSString *t in toks)
        if ([t hasPrefix:@"-L"] && t.length > 2) [dirs addObject:[t substringFromIndex:2]];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *t in toks) {
        if ([t hasPrefix:@"-l"] && t.length > 2) {
            NSString *stem = [t substringFromIndex:2], *found = nil;
            BOOL archive = NO;
            for (NSString *dir in dirs) {
                NSString *so = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"lib%@.so", stem]];
                if ([fm fileExistsAtPath:so]) { found = so; break; }
            }
            for (NSString *dir in dirs)
                if (!found && [fm fileExistsAtPath:[dir stringByAppendingPathComponent:
                                                    [NSString stringWithFormat:@"lib%@.a", stem]]]) archive = YES;
            // The C library's own names: the row's DT_NEEDED already covers
            // them (glibc's libpthread, libdl and librt are libc.so.6 since
            // 2.34; bionic's are libc.so), as in the port.
            if (!found && !archive && [@[@"c", @"m", @"dl", @"pthread", @"rt"] containsObject:stem]) continue;
            if (!found) {
                fprintf(stderr, archive
                    ? "xcc: error: %s: lib%s.a is an archive, which this driver does not link for '%s'\n"
                    : "xcc: error: %s: no lib%s.so on the -L path\n",
                    t.UTF8String, stem.UTF8String, opts.effectiveTarget.name.UTF8String);
                return nil;
            }
            if (![out containsObject:found]) [out addObject:found];
        } else if ([t.pathExtension isEqualToString:@"so"] && ![t hasPrefix:@"-"]) {
            if (![fm fileExistsAtPath:t]) {
                fprintf(stderr, "xcc: error: -Xlinker '%s': no such file\n", t.UTF8String);
                return nil;
            }
            if (![out containsObject:t]) [out addObject:t];
        }
    }
    return out;
}

static BOOL x86SelfHostCanIgnoreLinkFlags(XTCommandLineOptions *opts) {
    for (NSString *arg in opts.linkerArgs) {
        if (!arg.length) continue;
        NSString *t = [arg hasPrefix:@"-Wl,"] ? [arg substringFromIndex:4] : arg;
        BOOL allFiles = YES;
        for (NSString *piece in [t componentsSeparatedByString:@","])
            if (piece.length && !x86LinkTokenIsFileInput(piece)) { allFiles = NO; break; }
        if (allFiles) continue;                 // objects/archives: we can take these
        return NO;
    }
    const char *ld = getenv("XTC_LDFLAGS");
    if (ld && *ld) {
        for (NSString *tok in [@(ld) componentsSeparatedByCharactersInSet:
                               [NSCharacterSet whitespaceCharacterSet]])
            if (tok.length && ![tok hasPrefix:@"-L"]) return NO;
    }
    return YES;
}

static int androidClangRefused(void);                     // defined below
static NSArray<NSString *> *_Nullable arm64ClangRuntime(XTCommandLineOptions *opts, NSString *support,
                                                        NSString *prog, BOOL forLibrary);

// arm64 self-hosting is the DEFAULT: the in-house assembler + Mach-O writer +
// ad-hoc signer produce the binary with no clang, no system as, no codesign.
// `--no-self-host` forces the clang path (`--self-host` remains accepted, and is
// now simply an explicit affirmation of the default). Anything the in-house linker
// genuinely cannot resolve still falls back to clang on its own, so the flip can
// only change WHICH tool links a program that both can link.
//
// The in-house writer emits **Mach-O**, so `-A arm64` always means an
// arm64-macOS binary regardless of the build host — there is no arm64-Linux
// backend. On macOS this is the default (a native build); on any other host it
// is a CROSS-compile to macOS, which only the in-house writer can do (no clang
// on Linux targets arm64-macOS), so `--self-host` there is honoured, not gated
// away. The writer, signer and runtime are all host-independent, so a Linux or
// Windows box produces the same Mach-O a Mac would.
//
// The one thing a non-Mac host cannot do is resolve macOS SDK `.tbd`/framework
// imports (there is no SDK present), so a program that needs those still can't
// be built there — but that surfaces as a normal missing-symbol error, not as a
// silent host gate.

// A clang fallback after the IN-HOUSE tool has FAILED hides exactly the defects
// we most want to see: the backend emitting something its own assembler cannot
// take. That silhouette has now appeared three times — `@GOTPAGE`/`@GOTPAGEOFF`
// (#999), `uaddlp` from the vectoriser (bug 028), and nine x86-64 SIMD
// mnemonics (bug 029) — and every one of them was invisible on the default path
// because the fallback quietly produced a working binary.
//
// So the fallback is now OFF: a failed in-house link is a failed build, and it
// says which tool gave up. `XTC_ALLOW_CLANG_FALLBACK=1` restores the old
// behaviour for anyone who needs to get work done while a gap is being fixed.
static BOOL clangFallbackAllowed(void) {
    const char *e = getenv("XTC_ALLOW_CLANG_FALLBACK");
    return e && *e && strcmp(e, "0") != 0;
}

// `-fmalloc=mimalloc`: the mimalloc object for this arch, or nil.
//
// Returned as a path to be placed FIRST among the link inputs. Under a static
// link an ARCHIVE member is pulled only to satisfy an undefined symbol, so a
// mimalloc `.a` would override only the part of the malloc family libc had not
// already supplied — two allocators in one program, and a `free` handed a
// pointer the other owns. A plain object is unconditional. See
// support/MIMALLOC.md.
static NSString * _Nullable mimallocObjectFor(NSString *arch, const char *argv0,
                                              XTCommandLineOptions *opts) {
    if (![opts.hostMalloc isEqualToString:@"mimalloc"]) return nil;
    NSString *support = resolveSupportRoot(argv0, opts);
    if (!support) return nil;
    NSString *p = [support stringByAppendingPathComponent:
                   [NSString stringWithFormat:@"%@/runtime/mimalloc.o", arch]];
    return [[NSFileManager defaultManager] fileExistsAtPath:p] ? p : nil;
}

// The in-house x86-64 link's half of -fmalloc=mimalloc: the object goes in as
// the FIRST object input (the linker merges objects in order, after the
// assembled sources), so libc's malloc members are never pulled. It used to be
// added on the clang path only, which made the flag a silent no-op on the
// default path. A requested allocator that is missing is an error, not a
// quiet fall back to the system one.
static BOOL x86AddMimalloc(const char *argv0, XTCommandLineOptions *opts,
                           NSMutableArray<NSString *> *args) {
    if (![opts.hostMalloc isEqualToString:@"mimalloc"]) return YES;
    NSString *mi = mimallocObjectFor(@"x86_64", argv0, opts);
    if (!mi) {
        fprintf(stderr, "xcc: error: -fmalloc=mimalloc needs x86_64/runtime/mimalloc.o "
                        "in the support tree, and it is not there\n");
        return NO;
    }
    [args addObject:mi];
    return YES;
}

// The system toolchain finished a build the in-house one was supposed to do.
// That is never a detail: it means the binary in front of you was NOT produced
// by this compiler's own assembler/linker, so any gap in them is invisible to
// you and to every test that just checks the program runs.
//
// It hid a DEAD win64 linker. #1083 regenerated the freestanding runtime without
// -DXT_WIN64, so the in-house link failed on every program that prints — and the
// driver answered with a one-line `note:` and a mingw retry, reporting success.
// The differential that should have caught it counts a link failure as an ORACLE
// failure, so it went to 0-compared and still printed `ok`. Two quiet fallbacks,
// two weeks.
//
// So this is a WARNING, on by default, and it names what was skipped. Suppress
// it with -Wno-toolchain-fallback only where the fallback is the deliberate
// choice — which should be almost nowhere, and never in our own scripts.
static void warnToolchainFallback(XTCommandLineOptions *opts,
                                  const char *what, const char *why) {
    if ([opts.suppressedWarnings containsObject:@"toolchain-fallback"]) return;
    fprintf(stderr,
        "xcc: warning: %s was built by the SYSTEM toolchain, not the in-house one.\n"
        "  Reason: %s\n"
        "  The in-house assembler/linker did not produce this binary, so a gap in\n"
        "  them is not visible here. Silence with -Wno-toolchain-fallback if this\n"
        "  fallback is deliberate.\n",
        what, why);
}

// Report a refused fallback. Returns the exit status the caller should return.
static int clangFallbackRefused(const char *what) {
    fprintf(stderr,
        "xcc: error: %s failed, and the clang fallback is disabled.\n"
        "  The in-house toolchain could not build this. That is a REAL gap — most\n"
        "  likely the backend emitted something the in-house assembler does not\n"
        "  implement yet. Re-run with -V to see the failing line.\n"
        "  Set XTC_ALLOW_CLANG_FALLBACK=1 to fall back to clang meanwhile.\n",
        what);
    return 1;
}

// If --sign was given, run xcc-sign over the finished Mach-O as a last stage,
// replacing the default ad-hoc signature with a developer one. Returns 0 when
// nothing was requested or signing succeeded, non-zero (already reported) on
// failure. Only meaningful for Mach-O outputs (arm64 / ios).
static int signIfRequested(XTCommandLineOptions *opts, const char *argv0, NSString *outPath) {
    if (!opts.signIdentityPath) return 0;
    NSString *tool = resolveSiblingTool(argv0, @"xcc-sign");
    if (!tool) { fprintf(stderr, "xcc: error: --sign needs xcc-sign (not found)\n"); return 1; }
    NSMutableArray<NSString *> *args =
        [@[@"--identity", opts.signIdentityPath, @"--identifier",
           outPath.lastPathComponent, outPath] mutableCopy];
    if (opts.signEntitlementsPath)
        [args insertObject:opts.signEntitlementsPath atIndex:2],
        [args insertObject:@"--entitlements" atIndex:2];
    int rc = runChild(tool, args);
    if (rc != 0) { fprintf(stderr, "xcc: error: xcc-sign failed (rc=%d)\n", rc); return rc; }
    if (!opts.quiet)
        fprintf(stderr, "xcc: developer-signed -> '%s'\n", outPath.UTF8String);
    return 0;
}

// --uses-permission NAME[=reason] (#1182): the name, and the reason or nil.
static NSString *permissionBase(NSString *arg) {
    NSRange r = [arg rangeOfString:@"="];
    return r.location == NSNotFound ? arg : [arg substringToIndex:r.location];
}
static NSString *permissionReason(NSString *arg) {
    NSRange r = [arg rangeOfString:@"="];
    return r.location == NSNotFound ? nil : [arg substringFromIndex:r.location + 1];
}

// The Info.plist usage-description key a permission needs on macOS and iOS,
// or nil for a name Apple has no key for (INTERNET, an Android-only name).
static NSString *appleUsageKey(NSString *name) {
    NSDictionary<NSString *, NSString *> *t = @{
        @"CAMERA": @"NSCameraUsageDescription",
        @"MICROPHONE": @"NSMicrophoneUsageDescription",
        @"LOCATION": @"NSLocationWhenInUseUsageDescription",
        @"LOCATION_WHEN_IN_USE": @"NSLocationWhenInUseUsageDescription",
        @"PHOTOS": @"NSPhotoLibraryUsageDescription",
        @"CONTACTS": @"NSContactsUsageDescription",
        @"BLUETOOTH": @"NSBluetoothAlwaysUsageDescription",
        @"LOCAL_NETWORK": @"NSLocalNetworkUsageDescription",
    };
    return t[name];
}

// Merge `from` into `into`: a dict under a key both have merges the same way,
// an array gains the elements it lacks, any other value is replaced.
static void mergePlistDict(NSMutableDictionary *into, NSDictionary *from) {
    for (id key in from) {
        id v = from[key], have = into[key];
        if ([have isKindOfClass:[NSDictionary class]] && [v isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *m = [have mutableCopy];
            mergePlistDict(m, v);
            into[key] = m;
        } else if ([have isKindOfClass:[NSArray class]] && [v isKindOfClass:[NSArray class]]) {
            NSMutableArray *m = [have mutableCopy];
            for (id e in (NSArray *)v)
                if ([e isKindOfClass:[NSArray class]] || [e isKindOfClass:[NSDictionary class]]
                    || ![m containsObject:e]) [m addObject:e];
            into[key] = m;
        } else {
            into[key] = v;
        }
    }
}

// --emit-app (#1182): turn the linked executable at `exePath` into an .app
// bundle (`-o Name.app` or `-o Name` both give Name.app, executable Name:
// Contents/MacOS/Name on macOS, at the top on iOS). With --sign (iOS) the
// bundle is sealed and the executable signed over Info.plist and the seal.
// A launchd service name: letters, digits, '.', '-' and '_'.
static BOOL appServiceNameOK(NSString *n) {
    if (n.length == 0 || n.length > 200) return NO;
    for (NSUInteger i = 0; i < n.length; i++) {
        unichar c = [n characterAtIndex:i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_'))
            return NO;
    }
    return YES;
}

// The launchd plist for service `svc`, run on demand from the app's
// Contents/MacOS/<worker> for the first message to its Mach service.
static NSString *appServicePlist(NSString *svc, NSString *worker, NSString *bundleId) {
    return [NSString stringWithFormat:
        @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
        "<plist version=\"1.0\">\n<dict>\n\t<key>AssociatedBundleIdentifiers</key>\n\t<array>\n\t\t<string>%@</string>\n"
        "\t</array>\n\t<key>BundleProgram</key>\n\t<string>Contents/MacOS/%@</string>\n\t<key>Label</key>\n\t<string>%@</string>\n"
        "\t<key>MachServices</key>\n\t<dict>\n\t\t<key>%@</key>\n\t\t<true/>\n\t</dict>\n</dict>\n</plist>\n",
        bundleId, worker, svc, svc];
}

// The Info.plist of an --app-extension bundle: the extension's identity (the
// app's bundle identifier and the worker's name), the worker as its
// executable, the service the worker serves (XCIPCServiceName), and the
// NSExtension declaration.
static NSString *appExtensionPlist(NSString *svc, NSString *worker, NSString *bundleId, BOOL sim) {
    return [NSString stringWithFormat:
        @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
        "<plist version=\"1.0\">\n<dict>\n\t<key>CFBundleDevelopmentRegion</key>\n\t<string>en</string>\n"
        "\t<key>CFBundleExecutable</key>\n\t<string>%@</string>\n\t<key>CFBundleIdentifier</key>\n\t<string>%@.%@</string>\n"
        "\t<key>CFBundleInfoDictionaryVersion</key>\n\t<string>6.0</string>\n\t<key>CFBundleName</key>\n\t<string>%@</string>\n"
        "\t<key>CFBundlePackageType</key>\n\t<string>XPC!</string>\n\t<key>CFBundleShortVersionString</key>\n\t<string>1.0</string>\n"
        "\t<key>CFBundleVersion</key>\n\t<string>1</string>\n\t<key>CFBundleSupportedPlatforms</key>\n\t<array>\n\t\t<string>%@</string>\n"
        "\t</array>\n\t<key>MinimumOSVersion</key>\n\t<string>15.0</string>\n\t<key>NSExtension</key>\n\t<dict>\n"
        "\t\t<key>NSExtensionPointIdentifier</key>\n\t\t<string>com.apple.ui-services</string>\n\t</dict>\n"
        "\t<key>XCIPCServiceName</key>\n\t<string>%@</string>\n</dict>\n</plist>\n",
        worker, bundleId, worker, worker, sim ? @"iPhoneSimulator" : @"iPhoneOS", svc];
}

// Whether a 64-bit Mach-O carries a code signature with a CodeDirectory.
static BOOL machOHasCodeDirectory(NSData *d) {
    const uint8_t *b = d.bytes;
    NSUInteger n = d.length;
    if (n < 32 || (b[0] | b[1] << 8 | b[2] << 16 | (uint32_t)b[3] << 24) != 0xFEEDFACF) return NO;
    uint32_t ncmds = b[16] | b[17] << 8 | b[18] << 16 | (uint32_t)b[19] << 24;
    NSUInteger p = 32;
    for (uint32_t i = 0; i < ncmds && p + 16 <= n; i++) {
        uint32_t cmd = b[p] | b[p + 1] << 8 | b[p + 2] << 16 | (uint32_t)b[p + 3] << 24;
        uint32_t sz = b[p + 4] | b[p + 5] << 8 | b[p + 6] << 16 | (uint32_t)b[p + 7] << 24;
        if (sz < 8) return NO;
        if (cmd == 0x1d) {
            uint32_t off = b[p + 8] | b[p + 9] << 8 | b[p + 10] << 16 | (uint32_t)b[p + 11] << 24;
            if ((NSUInteger)off + 20 > n) return NO;
            uint32_t magic = (uint32_t)b[off] << 24 | b[off + 1] << 16 | b[off + 2] << 8 | b[off + 3];
            uint32_t count = (uint32_t)b[off + 8] << 24 | b[off + 9] << 16 | b[off + 10] << 8 | b[off + 11];
            uint32_t slot0 = (uint32_t)b[off + 12] << 24 | b[off + 13] << 16 | b[off + 14] << 8 | b[off + 15];
            return magic == 0xfade0cc0 && count > 0 && slot0 == 0;
        }
        p += sz;
    }
    return NO;
}

// The bundle -o names: the path itself when it ends in .app, else with .app
// added.
static NSString *appBundlePath(NSString *out) {
    return [out.pathExtension isEqualToString:@"app"] ? out : [out stringByAppendingString:@".app"];
}

// The bundle being built beside its target (#1884), removed on the way out
// unless it was moved into place.
static NSString *gAppStage;
static void removeAppStage(void) {
    if (gAppStage) [[NSFileManager defaultManager] removeItemAtPath:gAppStage error:NULL];
}
static NSString *appStagePath(NSString *app) {
    return [NSString stringWithFormat:@"%@.xcc-%d", app, (int)getpid()];
}

static NSArray<NSString *> *compilerOwnRoots(const char *argv0, XTCommandLineOptions *opts);
static NSString *absoluteDir(NSString *dir);
static BOOL dirIsUnder(NSString *abs, NSString *root);

static uint32_t rd32le(const uint8_t *b, NSUInteger o) {
    return (uint32_t)b[o] | ((uint32_t)b[o+1] << 8) | ((uint32_t)b[o+2] << 16) | ((uint32_t)b[o+3] << 24);
}
static void wr32le(uint8_t *b, NSUInteger o, uint32_t v) {
    b[o] = (uint8_t)v; b[o+1] = (uint8_t)(v >> 8); b[o+2] = (uint8_t)(v >> 16); b[o+3] = (uint8_t)(v >> 24);
}
static NSString *machoCmdString(const uint8_t *b, NSUInteger off, NSUInteger end) {
    NSUInteger k = off;
    while (k < end && b[k]) k++;
    return [[NSString alloc] initWithBytes:b + off length:k - off encoding:NSUTF8StringEncoding] ?: @"";
}

// A shipped image's run paths (#1919): as the port's bundleOwnRpaths. Each
// library one of `img`'s `@rpath/` loads finds through a run path under one
// of xcc's own roots (first match, as the loader takes it) is added to
// `libNames`/`libPaths`, and those run paths become one `entry` where the
// first was. nil when nothing changed; nil with *why set when it did not fit.
static NSData *bundleOwnRpaths(NSArray<NSString *> *roots, NSData *img, NSString *imgDir, NSString *entry,
                               NSMutableArray<NSString *> *libNames, NSMutableArray<NSString *> *libPaths,
                               NSString **why) {
    const uint8_t *b = img.bytes;
    NSUInteger flen = img.length;
    if (flen < 32 || rd32le(b, 0) != 0xFEEDFACFu) return nil;
    uint32_t ncmds = rd32le(b, 16), sizeofcmds = rd32le(b, 20);
    if (32 + (NSUInteger)sizeofcmds > flen) return nil;
    NSMutableArray<NSString *> *rpDirs = [NSMutableArray array], *rpRaw = [NSMutableArray array], *loads = [NSMutableArray array];
    NSMutableArray<NSNumber *> *rpOwn = [NSMutableArray array];
    BOOL any = NO;
    NSUInteger p = 32;
    for (uint32_t i = 0; i < ncmds; i++) {
        uint32_t cmd = rd32le(b, p), csize = rd32le(b, p + 4);
        if (csize < 12 || p + csize > 32 + (NSUInteger)sizeofcmds) return nil;
        if (cmd == 0x8000001Cu) {
            NSString *rp = machoCmdString(b, p + rd32le(b, p + 8), p + csize);
            NSString *dir = nil;
            if ([rp hasPrefix:@"@loader_path"]) dir = absoluteDir([imgDir stringByAppendingString:[rp substringFromIndex:12]]);
            else if ([rp hasPrefix:@"/"]) dir = rp;
            BOOL own = NO;
            for (NSString *r in roots) if (dir && dirIsUnder(dir, r)) own = YES;
            if (own) any = YES;
            [rpDirs addObject:dir ?: @""]; [rpRaw addObject:rp]; [rpOwn addObject:@(own)];
        } else if (cmd == 0xCu || cmd == 0x80000018u || cmd == 0x8000001Fu || cmd == 0x20u) {
            NSString *nm = machoCmdString(b, p + rd32le(b, p + 8), p + csize);
            if ([nm hasPrefix:@"@rpath/"]) [loads addObject:[nm substringFromIndex:7]];
        }
        p += csize;
    }
    if (!any) return nil;
    for (NSString *nm in loads) {
        for (NSUInteger k = 0; k < rpDirs.count; k++) {
            if (!rpDirs[k].length) continue;
            NSString *f = [rpDirs[k] stringByAppendingPathComponent:nm];
            if (![[NSFileManager defaultManager] fileExistsAtPath:f]) continue;
            if (rpOwn[k].boolValue && ![libNames containsObject:nm]) { [libNames addObject:nm]; [libPaths addObject:f]; }
            break;
        }
    }
    NSMutableData *cmds = [NSMutableData data];
    uint32_t n = 0;
    NSUInteger r = 0;
    BOOL placed = NO;
    for (NSUInteger k = 0; k < rpRaw.count; k++)
        if (!rpOwn[k].boolValue && [rpRaw[k] isEqualToString:entry]) placed = YES;
    p = 32;
    for (uint32_t i = 0; i < ncmds; i++) {
        uint32_t cmd = rd32le(b, p), csize = rd32le(b, p + 4);
        BOOL keep = YES;
        if (cmd == 0x8000001Cu) {
            BOOL own = rpOwn[r++].boolValue;
            if (own) {
                keep = NO;
                if (!placed) {
                    placed = YES;
                    const char *e = entry.UTF8String;
                    uint32_t sz = (uint32_t)((12 + strlen(e) + 1 + 7) & ~(size_t)7);
                    NSMutableData *c = [NSMutableData dataWithLength:sz];
                    uint8_t *cb = c.mutableBytes;
                    wr32le(cb, 0, 0x8000001Cu); wr32le(cb, 4, sz); wr32le(cb, 8, 12);
                    memcpy(cb + 12, e, strlen(e));
                    [cmds appendData:c];
                    n++;
                }
            }
        }
        if (keep) { [cmds appendBytes:b + p length:csize]; n++; }
        p += csize;
    }
    if (cmds.length > sizeofcmds) {
        *why = [NSString stringWithFormat:@"no room for the run path %@ in its load commands", entry];
        return nil;
    }
    NSMutableData *out = [img mutableCopy];
    uint8_t *ob = out.mutableBytes;
    memset(ob + 32, 0, sizeofcmds);
    memcpy(ob + 32, cmds.bytes, cmds.length);
    wr32le(ob, 16, n);
    wr32le(ob, 20, (uint32_t)cmds.length);
    return [out isEqualToData:img] ? nil : out;
}

static int emitAppBundle(XTCommandLineOptions *opts, const char *argv0, NSString *exePath) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL ios = opts.applePlatform != nil;
    BOOL sim = [opts.applePlatform isEqualToString:@"ios-sim"];
    NSString *app = appBundlePath(opts.appOutputPath ?: exePath);
    NSString *name = app.lastPathComponent.stringByDeletingPathExtension;
    NSString *bundleId = opts.bundleId ?: [@"org.compile_xc." stringByAppendingString:name];
    NSMutableDictionary *info = [@{
        @"CFBundleDevelopmentRegion": @"en", @"CFBundleExecutable": name, @"CFBundleIdentifier": bundleId,
        @"CFBundleInfoDictionaryVersion": @"6.0", @"CFBundleName": name, @"CFBundlePackageType": @"APPL",
        @"CFBundleShortVersionString": @"1.0", @"CFBundleVersion": @"1",
    } mutableCopy];
    if (ios) {
        info[@"CFBundleSupportedPlatforms"] = @[sim ? @"iPhoneSimulator" : @"iPhoneOS"];
        info[@"LSRequiresIPhoneOS"] = @YES;
        info[@"MinimumOSVersion"] = @"15.0";
        info[@"UIDeviceFamily"] = @[@1, @2];
        info[@"UILaunchScreen"] = @{};
    } else {
        info[@"LSMinimumSystemVersion"] = @"11.0";
        info[@"NSHighResolutionCapable"] = @YES;
    }
    for (NSString *arg in opts.usesPermissions) {
        NSString *pn = permissionBase(arg), *why = permissionReason(arg), *key = appleUsageKey(pn);
        if (!key) continue;
        if (why.length == 0) {
            fprintf(stderr, "xcc: error: --uses-permission %s needs a reason on macOS and iOS (%s=\"why the app asks\"): "
                            "it becomes the %s the system shows\n", pn.UTF8String, pn.UTF8String, key.UTF8String);
            return 1;
        }
        info[key] = why;
        if ([pn isEqualToString:@"CAMERA"] && !ios) info[@"NSCameraUseContinuityCameraDeviceType"] = @YES;
    }
    for (NSString *path in opts.plistMerges) {
        NSData *d = [NSData dataWithContentsOfFile:path];
        if (!d) { fprintf(stderr, "xcc: error: --plist-merge: cannot read '%s'\n", path.UTF8String); return 1; }
        NSPropertyListFormat fmt = 0;
        id frag = [NSPropertyListSerialization propertyListWithData:d options:0 format:&fmt error:NULL];
        if (![frag isKindOfClass:[NSDictionary class]] || fmt != NSPropertyListXMLFormat_v1_0) {
            fprintf(stderr, "xcc: error: --plist-merge: '%s' is not an XML plist whose root is a dict\n", path.UTF8String);
            return 1;
        }
        mergePlistDict(info, frag);
    }
    NSData *exe = [NSData dataWithContentsOfFile:exePath];
    if (!exe) { fprintf(stderr, "xcc: error: cannot read '%s'\n", exePath.UTF8String); return 1; }
    // The libraries xcc's own install provides (#1919) go in the bundle's
    // Frameworks/, and the run paths that found them become one relative to
    // the executable: as the port.
    NSArray<NSString *> *ownRoots = compilerOwnRoots(argv0, opts);
    NSMutableArray<NSString *> *libNames = [NSMutableArray array], *libPaths = [NSMutableArray array];
    NSString *why = nil;
    NSData *exeMoved = bundleOwnRpaths(ownRoots, exe, absoluteDir(exePath.stringByDeletingLastPathComponent),
                                       ios ? @"@loader_path/Frameworks" : @"@loader_path/../Frameworks", libNames, libPaths, &why);
    if (why) { fprintf(stderr, "xcc: error: %s: %s\n", exePath.UTF8String, why.UTF8String); return 1; }
    if (exeMoved) exe = exeMoved;
    // Service workers (--app-service, --app-daemon): checked before anything
    // is written, so a refusal leaves no bundle behind. Each goes in
    // Contents/MacOS/ with its launchd plist, sealed as nested code by its
    // code directory hash; signed with the identity first when there is one.
    NSMutableArray<NSString *> *svcNames = [NSMutableArray array], *nestedRels = [NSMutableArray array];
    NSMutableArray<NSData *> *nestedData = [NSMutableArray array];
    NSMutableArray<NSNumber *> *nestedMoved = [NSMutableArray array];   // signed again even without an identity
    NSMutableArray<NSString *> *plistRels = [NSMutableArray array], *plistTexts = [NSMutableArray array];
    NSString *signTool = nil;
    if (opts.signIdentityPath || opts.appServices.count || opts.appDaemons.count || opts.appExtensions.count || exeMoved) {
        signTool = resolveSiblingTool(argv0, @"xcc-sign");
        if (!signTool) { fprintf(stderr, "xcc: error: --sign needs xcc-sign (not found)\n"); return 1; }
    }
    for (int pass = 0; pass < 2; pass++) {
        BOOL daemon = pass == 1;
        NSArray<NSString *> *specs = daemon ? opts.appDaemons : opts.appServices;
        const char *flag = daemon ? "--app-daemon" : "--app-service";
        for (NSString *spec in specs) {
            NSRange eq = [spec rangeOfString:@"="];
            NSString *svc = eq.location == NSNotFound ? nil : [spec substringToIndex:eq.location];
            NSString *worker = eq.location == NSNotFound ? nil : [spec substringFromIndex:eq.location + 1];
            if (!svc || !appServiceNameOK(svc) || worker.length == 0) {
                fprintf(stderr, "xcc: error: %s takes <name>=<worker>, the name letters, digits, '.', '-' and '_': '%s'\n", flag, spec.UTF8String);
                return 1;
            }
            if ([svcNames containsObject:svc]) {
                fprintf(stderr, "xcc: error: %s: the service '%s' is named twice\n", flag, svc.UTF8String);
                return 1;
            }
            [svcNames addObject:svc];
            NSString *base = worker.lastPathComponent;
            NSString *rel = [@"MacOS/" stringByAppendingString:base];
            if ([base isEqualToString:name]) {
                fprintf(stderr, "xcc: error: %s: the worker '%s' has the app's own executable's name\n", flag, base.UTF8String);
                return 1;
            }
            NSData *wd = [NSData dataWithContentsOfFile:worker];
            if (!wd) { fprintf(stderr, "xcc: error: %s: cannot read '%s'\n", flag, worker.UTF8String); return 1; }
            if (!machOHasCodeDirectory(wd)) {
                fprintf(stderr, "xcc: error: %s: '%s' is not a signed Mach-O executable (xcc signs what it links)\n", flag, worker.UTF8String);
                return 1;
            }
            NSData *wmoved = bundleOwnRpaths(ownRoots, wd, absoluteDir(worker.stringByDeletingLastPathComponent),
                                             @"@loader_path/../Frameworks", libNames, libPaths, &why);
            if (why) { fprintf(stderr, "xcc: error: %s: %s\n", worker.UTF8String, why.UTF8String); return 1; }
            if (![nestedRels containsObject:rel]) {
                [nestedRels addObject:rel]; [nestedData addObject:wmoved ?: wd]; [nestedMoved addObject:@(wmoved != nil)];
            }
            [plistRels addObject:[NSString stringWithFormat:@"Library/%@/%@.plist", daemon ? @"LaunchDaemons" : @"LaunchAgents", svc]];
            [plistTexts addObject:appServicePlist(svc, base, bundleId)];
        }
    }
    // The app extensions (--app-extension, iOS): each worker goes in
    // PlugIns/<worker>.appex/ as the extension's executable, with its own
    // Info.plist naming the service it serves (XCIPCServiceName); xcc-sign
    // seals the extension as its own bundle and signs the worker over that
    // seal, ad hoc unless --sign. The app's seal then lists the extension's
    // files as the app's own.
    NSMutableArray<NSString *> *extSvcs = [NSMutableArray array], *extBases = [NSMutableArray array];
    NSMutableArray<NSString *> *extDirs = [NSMutableArray array], *extIds = [NSMutableArray array];
    NSMutableArray<NSString *> *extPlists = [NSMutableArray array];
    NSMutableArray<NSData *> *extWorkers = [NSMutableArray array];
    for (NSString *spec in opts.appExtensions) {
        NSRange eq = [spec rangeOfString:@"="];
        NSString *svc = eq.location == NSNotFound ? nil : [spec substringToIndex:eq.location];
        NSString *worker = eq.location == NSNotFound ? nil : [spec substringFromIndex:eq.location + 1];
        if (!svc || !appServiceNameOK(svc) || worker.length == 0) {
            fprintf(stderr, "xcc: error: --app-extension takes <name>=<worker>, the name letters, digits, '.', '-' and '_': '%s'\n", spec.UTF8String);
            return 1;
        }
        if ([extSvcs containsObject:svc]) {
            fprintf(stderr, "xcc: error: --app-extension: the extension '%s' is named twice\n", svc.UTF8String);
            return 1;
        }
        [extSvcs addObject:svc];
        NSString *base = worker.lastPathComponent;
        if (!appServiceNameOK(base)) {
            fprintf(stderr, "xcc: error: --app-extension: the worker '%s' has a name an app extension cannot take (letters, digits, '.', '-' and '_')\n", base.UTF8String);
            return 1;
        }
        if ([base isEqualToString:name]) {
            fprintf(stderr, "xcc: error: --app-extension: the worker '%s' has the app's own executable's name\n", base.UTF8String);
            return 1;
        }
        if ([extBases containsObject:base]) {
            fprintf(stderr, "xcc: error: --app-extension: the worker '%s' is named twice\n", base.UTF8String);
            return 1;
        }
        NSData *wd = [NSData dataWithContentsOfFile:worker];
        if (!wd) { fprintf(stderr, "xcc: error: --app-extension: cannot read '%s'\n", worker.UTF8String); return 1; }
        if (!machOHasCodeDirectory(wd)) {
            fprintf(stderr, "xcc: error: --app-extension: '%s' is not a signed Mach-O executable (xcc signs what it links)\n", worker.UTF8String);
            return 1;
        }
        NSData *wmoved = bundleOwnRpaths(ownRoots, wd, absoluteDir(worker.stringByDeletingLastPathComponent),
                                         @"@loader_path/../../Frameworks", libNames, libPaths, &why);
        if (why) { fprintf(stderr, "xcc: error: --app-extension: %s\n", why.UTF8String); return 1; }
        [extBases addObject:base];
        [extDirs addObject:[NSString stringWithFormat:@"PlugIns/%@.appex", base]];
        [extIds addObject:[NSString stringWithFormat:@"%@.%@", bundleId, base]];
        [extPlists addObject:appExtensionPlist(svc, base, bundleId, sim)];
        [extWorkers addObject:wmoved ?: wd];
    }
    // The libraries found above, and any of xcc's they load in turn, in
    // Frameworks/: their own run paths into the install become @loader_path;
    // sealed as nested code, signed with the identity first.
    for (NSUInteger k = 0; k < libNames.count; k++) {
        NSData *ld = [NSData dataWithContentsOfFile:libPaths[k]];
        if (!ld) { fprintf(stderr, "xcc: error: --emit-app: cannot read '%s'\n", libPaths[k].UTF8String); return 1; }
        NSData *lmoved = bundleOwnRpaths(ownRoots, ld, absoluteDir(libPaths[k].stringByDeletingLastPathComponent),
                                         @"@loader_path", libNames, libPaths, &why);
        if (why) { fprintf(stderr, "xcc: error: %s: %s\n", libPaths[k].UTF8String, why.UTF8String); return 1; }
        if (!machOHasCodeDirectory(lmoved ?: ld)) {
            fprintf(stderr, "xcc: error: --emit-app: '%s' is not a signed Mach-O library\n", libPaths[k].UTF8String);
            return 1;
        }
        [nestedRels addObject:[@"Frameworks/" stringByAppendingString:libNames[k]]];
        [nestedData addObject:lmoved ?: ld];
        [nestedMoved addObject:@(lmoved != nil)];
    }
    if (libNames.count && !signTool) {
        signTool = resolveSiblingTool(argv0, @"xcc-sign");
        if (!signTool) { fprintf(stderr, "xcc: error: --emit-app needs xcc-sign (not found)\n"); return 1; }
    }
    // The link wrote the executable into the staging bundle beside the target
    // (#1884); the bundle is built there and swapped in at the end.
    NSString *stage = appStagePath(app);
    NSString *top = ios ? stage : [stage stringByAppendingPathComponent:@"Contents"];
    NSString *exeDir = ios ? stage : [top stringByAppendingPathComponent:@"MacOS"];
    [fm createDirectoryAtPath:exeDir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *exeOut = [exeDir stringByAppendingPathComponent:name];
    NSString *plistPath = [top stringByAppendingPathComponent:@"Info.plist"];
    NSData *plist = [NSPropertyListSerialization dataWithPropertyList:info format:NSPropertyListXMLFormat_v1_0
                                                              options:0 error:NULL];
    if (!plist || ![plist writeToFile:plistPath atomically:YES]
        || ![@"APPL????" writeToFile:[top stringByAppendingPathComponent:@"PkgInfo"] atomically:YES
                            encoding:NSASCIIStringEncoding error:NULL]
        || ![exe writeToFile:exeOut atomically:YES]) {
        fprintf(stderr, "xcc: error: cannot write the bundle '%s'\n", app.UTF8String);
        return 1;
    }
    [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:exeOut error:NULL];
    // --provisioning-profile (#1185): embedded.mobileprovision at an iOS
    // bundle's top, embedded.provisionprofile in a macOS bundle's Contents/,
    // and sealed with the rest.
    NSString *profName = ios ? @"embedded.mobileprovision" : @"embedded.provisionprofile";
    if (opts.provisioningProfile) {
        NSData *prof = [NSData dataWithContentsOfFile:opts.provisioningProfile];
        if (!prof) {
            fprintf(stderr, "xcc: error: --provisioning-profile: cannot read '%s'\n", opts.provisioningProfile.UTF8String);
            return 1;
        }
        if (![prof writeToFile:[top stringByAppendingPathComponent:profName] atomically:YES]) {
            fprintf(stderr, "xcc: error: cannot write the bundle '%s'\n", app.UTF8String);
            return 1;
        }
    }
    if (libNames.count)
        [fm createDirectoryAtPath:[top stringByAppendingPathComponent:@"Frameworks"] withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSUInteger k = 0; k < nestedRels.count; k++) {
        NSString *wout = [top stringByAppendingPathComponent:nestedRels[k]];
        if (![nestedData[k] writeToFile:wout atomically:YES]) { fprintf(stderr, "xcc: error: cannot write '%s'\n", wout.UTF8String); return 1; }
        [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:wout error:NULL];
        NSString *nid = [nestedRels[k] hasPrefix:@"Frameworks/"] ? nestedRels[k].lastPathComponent.stringByDeletingPathExtension
                                                                 : nestedRels[k].lastPathComponent;
        if (opts.signIdentityPath || nestedMoved[k].boolValue) {
            NSArray<NSString *> *who = opts.signIdentityPath ? @[@"--identity", opts.signIdentityPath] : @[@"--adhoc"];
            int rc = runChild(signTool, [who arrayByAddingObjectsFromArray:@[@"--identifier", nid, wout]]);
            if (rc != 0) { fprintf(stderr, "xcc: error: xcc-sign failed (rc=%d)\n", rc); return rc; }
        }
    }
    for (NSUInteger k = 0; k < plistRels.count; k++) {
        [fm createDirectoryAtPath:[top stringByAppendingPathComponent:plistRels[k].stringByDeletingLastPathComponent]
      withIntermediateDirectories:YES attributes:nil error:NULL];
        if (![plistTexts[k] writeToFile:[top stringByAppendingPathComponent:plistRels[k]] atomically:YES
                                encoding:NSUTF8StringEncoding error:NULL]) {
            fprintf(stderr, "xcc: error: cannot write the bundle '%s'\n", app.UTF8String);
            return 1;
        }
    }
    for (NSUInteger k = 0; k < extDirs.count; k++) {
        NSString *ed = [top stringByAppendingPathComponent:extDirs[k]];
        [fm createDirectoryAtPath:ed withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *eexe = [ed stringByAppendingPathComponent:extBases[k]];
        NSString *eplist = [ed stringByAppendingPathComponent:@"Info.plist"];
        if (![extWorkers[k] writeToFile:eexe atomically:YES]
            || ![extPlists[k] writeToFile:eplist atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
            fprintf(stderr, "xcc: error: cannot write the bundle '%s'\n", app.UTF8String);
            return 1;
        }
        [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:eexe error:NULL];
        int rc = runChild(signTool, @[@"--seal-resources", ed, @"--resource", @"Info.plist"]);
        if (rc != 0) { fprintf(stderr, "xcc: error: xcc-sign failed (rc=%d)\n", rc); return rc; }
        NSMutableArray<NSString *> *eargs = [NSMutableArray array];
        if (opts.signIdentityPath) [eargs addObjectsFromArray:@[@"--identity", opts.signIdentityPath]];
        else [eargs addObject:@"--adhoc"];
        [eargs addObjectsFromArray:@[@"--identifier", extIds[k], @"--info-plist", eplist,
            @"--code-resources", [ed stringByAppendingPathComponent:@"_CodeSignature/CodeResources"], eexe]];
        if (opts.signEntitlementsPath && opts.signIdentityPath)
            [eargs insertObject:opts.signEntitlementsPath atIndex:2],
            [eargs insertObject:@"--entitlements" atIndex:2];
        rc = runChild(signTool, eargs);
        if (rc != 0) { fprintf(stderr, "xcc: error: xcc-sign failed (rc=%d)\n", rc); return rc; }
    }
    if (opts.signIdentityPath || svcNames.count || libNames.count || extDirs.count) {
        // Seal, then sign the executable over the seal: with the identity, or
        // ad hoc for an app that carries services (the system reads their
        // plists only from a sealed app) or libraries (#1919, nested code a
        // strict check wants sealed). A macOS bundle is sealed from Contents/
        // with the Mac rule set.
        NSMutableArray<NSString*>* seal = [@[@"--seal-resources", top, @"--resource", @"Info.plist", @"--resource", @"PkgInfo"] mutableCopy];
        if (!ios) [seal addObject:@"--macos"];
        if (opts.provisioningProfile) [seal addObjectsFromArray:@[@"--resource", profName]];
        for (NSString *p in plistRels) [seal addObjectsFromArray:@[@"--resource", p]];
        for (NSString *n in nestedRels) [seal addObjectsFromArray:@[@"--nested", n]];
        for (NSUInteger k = 0; k < extDirs.count; k++) {
            [seal addObjectsFromArray:@[@"--resource", [NSString stringWithFormat:@"%@/%@", extDirs[k], extBases[k]],
                @"--resource", [extDirs[k] stringByAppendingPathComponent:@"Info.plist"],
                @"--resource", [extDirs[k] stringByAppendingPathComponent:@"_CodeSignature/CodeResources"]]];
        }
        int rc = runChild(signTool, seal);
        if (rc != 0) { fprintf(stderr, "xcc: error: xcc-sign failed (rc=%d)\n", rc); return rc; }
        NSMutableArray<NSString *> *args = [NSMutableArray array];
        if (opts.signIdentityPath) [args addObjectsFromArray:@[@"--identity", opts.signIdentityPath]];
        else [args addObject:@"--adhoc"];
        [args addObjectsFromArray:@[@"--identifier", bundleId, @"--info-plist", plistPath,
            @"--code-resources", [top stringByAppendingPathComponent:@"_CodeSignature/CodeResources"], exeOut]];
        if (opts.signEntitlementsPath && opts.signIdentityPath)
            [args insertObject:opts.signEntitlementsPath atIndex:2],
            [args insertObject:@"--entitlements" atIndex:2];
        rc = runChild(signTool, args);
        if (rc != 0) { fprintf(stderr, "xcc: error: xcc-sign failed (rc=%d)\n", rc); return rc; }
    } else if (exeMoved) {
        int rc = runChild(signTool, @[@"--adhoc", @"--identifier", bundleId, exeOut]);
        if (rc != 0) { fprintf(stderr, "xcc: error: xcc-sign failed (rc=%d)\n", rc); return rc; }
    }
    // Swap the finished bundle in: the old one (if any) is moved aside, the
    // new one takes its name, and the old one goes. A failed move puts the old
    // one back.
    NSString *old = [NSString stringWithFormat:@"%@.xcc-%d-old", app, (int)getpid()];
    BOOL had = [fm fileExistsAtPath:app];
    if (had && rename(app.fileSystemRepresentation, old.fileSystemRepresentation) != 0) {
        fprintf(stderr, "xcc: error: cannot replace '%s'\n", app.UTF8String);
        return 1;
    }
    if (rename(stage.fileSystemRepresentation, app.fileSystemRepresentation) != 0) {
        if (had) rename(old.fileSystemRepresentation, app.fileSystemRepresentation);
        fprintf(stderr, "xcc: error: cannot replace '%s'\n", app.UTF8String);
        return 1;
    }
    gAppStage = nil;
    if (had) [fm removeItemAtPath:old error:NULL];
    if (!opts.quiet)
        fprintf(stderr, "xcc: app bundle%s -> '%s'\n", opts.signIdentityPath ? " (developer-signed)" : "", app.UTF8String);
    return 0;
}

// The last step of a Mach-O executable: an app bundle (--emit-app) or a
// developer signature (--sign).
static int finishMachO(XTCommandLineOptions *opts, const char *argv0, NSString *outPath) {
    if (opts.emitApp) return emitAppBundle(opts, argv0, outPath);
    return signIfRequested(opts, argv0, outPath);
}

// In-house by DEFAULT on x86_64, win64 and arm9 — arm64 has its own
// useSelfHost below, host-gated because it writes Mach-O. `--no-self-host`
// forces the external toolchain; `--self-host` is still accepted and is now an
// affirmation of the default rather than a request.
//
// "No external toolchain" is what happens when you type nothing, which was the
// whole point. Every call site still falls back on its own when the in-house
// path genuinely cannot do the job — a `-l` it cannot satisfy, a raw linker
// flag — so this changes WHICH tool links a program both could link, and
// nothing else.
//
// It was NOT flipped the first time it was tried, and that is worth keeping:
// flipping took the corpus from 389 fixtures built to 375, because this tree
// refuses a silent clang fallback and a gap therefore becomes a hard error.
// Four gaps had to close first — `_xtc_sinit_run` missing from the freestanding
// runtime (#1173), the real libc reached through archive reading (#1170,
// #1174), two SSE mnemonics (#1175), and `getpid`, which mingw had been quietly
// supplying to win64 (#1176). Each was found by measuring, not by reasoning:
// the corpus named every one of them.
//
// With them closed, both targets match the toolchain they replace:
//   x86_64  389 built, compile-fail 0, PASS 387 — musl-clang's number exactly,
//           on the same two pre-existing failures (hfa_struct_return,
//           vectorize_outer_iv_addend).
//   win64   388 built, compile-fail 1, PASS 387 — the mingw baseline, on the
//           same two (cvariadic_call, vectorize_outer_iv_addend).
//
// Re-measure both before touching this gate; a regression here is silent from
// the compiler's side and only the sweeps see it.

// The static musl libc. Used by the IN-HOUSE link: our own linker reads `.a`
// archives now (#1170), so a program calling a real C function needs the
// library rather than a reimplementation of it. Resolution order: the env
// override, the dev-machine toolchain, then the copy `make install` vendors
// into the install as lib/xc/x86_64-sysroot (task #32) — which is what keeps
// `-A x86_64` toolchain-free on a machine that never saw /opt/clang.
//
// Nil means NO pool anywhere, and since the runtime's heap delegates to
// calloc/free that is fatal for a static executable — even main(){return 42}
// references libc. The old "a freestanding program that touches no libc links
// exactly as before" property died with that delegation; callers hard-error
// via x86MissingPool() rather than letting the link fail on 'calloc' five
// layers down.
static NSString * _Nullable x86MuslLibc(NSString * _Nullable support) {
    NSFileManager *fm = [NSFileManager defaultManager];
    const char *tcEnv = getenv("XTC_X86_64_TOOLCHAIN");
    NSString *tc = tcEnv ? @(tcEnv) : @"/opt/clang/linux";
    NSString *a = [tc stringByAppendingPathComponent:@"x86_64-linux-musl/lib/libc.a"];
    if ([fm fileExistsAtPath:a]) return a;
    NSString *v = [support stringByAppendingPathComponent:@"x86_64-sysroot/libc.a"];
    return (v && [fm fileExistsAtPath:v]) ? v : nil;
}

static int x86MissingPool(NSString * _Nullable support) {
    const char *tcEnv = getenv("XTC_X86_64_TOOLCHAIN");
    fprintf(stderr,
        "xcc: error: the x86-64 static link needs musl's libc.a, and no copy was found.\n"
        "  Looked beside %s%s and in %s/x86_64-sysroot.\n"
        "  `make install` vendors the pool into the install when /opt/clang/linux\n"
        "  exists; otherwise point XTC_X86_64_TOOLCHAIN at a musl cross toolchain.\n",
        tcEnv ? tcEnv : "/opt/clang/linux",
        tcEnv ? " (XTC_X86_64_TOOLCHAIN)" : "",
        support ? support.UTF8String : "(no support root)");
    return 1;
}

// The compiler-support builtins beside it (finding #16). C code compiled by
// clang/gcc calls libgcc for what the ISA lacks an instruction for — 128-bit
// division (`__udivti3`, mbedcrypto's bignum), soft-float oddments — and
// neither our runtime nor musl defines those. The pool goes LAST: builtins
// are freestanding, so nothing they pull can re-open an earlier archive.
static NSString * _Nullable x86MuslLibgcc(NSString * _Nullable support) {
    NSFileManager *fm = [NSFileManager defaultManager];
    const char *tcEnv = getenv("XTC_X86_64_TOOLCHAIN");
    NSString *tc = tcEnv ? @(tcEnv) : @"/opt/clang/linux";
    NSString *a = [tc stringByAppendingPathComponent:@"x86_64-linux-musl/lib/libgcc.a"];
    if ([fm fileExistsAtPath:a]) return a;
    NSString *v = [support stringByAppendingPathComponent:@"x86_64-sysroot/libgcc.a"];
    return (v && [fm fileExistsAtPath:v]) ? v : nil;
}

// The Windows C runtime, same idea as x86MuslLibc() — a POOL our own linker
// pulls from, not a toolchain we shell out to. Nil when the sysroot is absent,
// which is not an error: a program touching no libc links exactly as before.
//
// TWO archives, and the split is not arbitrary. libmingwex.a is mingw's own
// static C99 code; libmsvcrt.a carries the `ucrt_extra` objects, which is where
// snprintf actually lives. Neither is msvcrt.dll itself — msvcrt's printf is
// not C99-conformant, so mingw ships its own and reaches the real formatter
// through `__imp___stdio_common_vsprintf` in ucrtbase.dll, resolved from
// win32-imports.map. That indirection is why adding msvcrt to the import map
// alone could never have worked.
// Unlike x86-64, absence stays non-fatal: the win64 freestanding runtime
// carries its own allocator and printf, so a program touching no real C
// function links and runs with no pool at all (verified: Stdio.printf under
// wine with the toolchain hidden). Each archive falls back to the install's
// vendored lib/xc/win64-sysroot copy (task #32) independently.
static NSArray<NSString *> * _Nullable win64Libc(NSString * _Nullable support) {
    const char *tcEnv = getenv("XTC_WIN64_TOOLCHAIN");
    NSString *tc = tcEnv ? @(tcEnv) : @"/opt/clang/win64";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *vend = [support stringByAppendingPathComponent:@"win64-sysroot"];
    NSString *(^find)(NSString *) = ^NSString *(NSString *rel) {
        NSString *p = [tc stringByAppendingPathComponent:
                       [@"x86_64-w64-mingw32/" stringByAppendingString:rel]];
        if ([fm fileExistsAtPath:p]) return p;
        NSString *v = [vend stringByAppendingPathComponent:rel.lastPathComponent];
        return (v && [fm fileExistsAtPath:v]) ? v : nil;
    };
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *n in @[@"lib/libmingwex.a", @"lib/libmsvcrt.a"]) {
        NSString *p = find(n);
        if (p) [out addObject:p];
    }
    // The compiler-support builtins, LAST (finding #16, the win64 face of it):
    // 128-bit division and friends that C members reference and no libc
    // defines. Freestanding, so nothing it pulls re-opens an earlier archive.
    NSString *rt = find(@"clang-rt/libclang_rt.builtins-x86_64.a");
    if (rt) [out addObject:rt];
    return out.count ? out : nil;
}

static BOOL selfHostByDefault(XTCommandLineOptions *opts) {
    return !opts.noSelfHost;
}

static BOOL useSelfHost(XTCommandLineOptions *opts) {
    // In-house on EVERY host (task #32). This was opt-in on non-Apple hosts
    // ("a bare -A arm64 there is unusual"), but off-by-default meant `-A
    // arm64` on Linux/Windows failed by default — there is no clang-for-mac
    // fallback on those hosts AT ALL, which is exactly why the in-house
    // writer exists. Caveat that stays: -l against macOS SYSTEM libraries
    // needs the SDK's .tbd stubs (macosSdkLibDirs), which only an Apple host
    // has — plain programs and xtc-library links are the cross shape.
    return !opts.noSelfHost;
}

// The macOS SDK's usr/lib dirs — where the `.tbd` text stubs for shared-cache
// system libraries live (a real `/usr/lib/lib*.dylib` no longer exists on disk).
// $SDKROOT wins; else the version-independent `MacOSX.sdk` symlink under Xcode or
// the Command Line Tools. Empty if no SDK is found (→ those -l fall back to clang).
// The Apple SDK roots for a platform: $SDKROOT first, then the
// version-independent .sdk symlinks under Xcode (and, for macOS only, the
// Command Line Tools). `platform` is opts.applePlatform — nil means macOS.
static NSArray<NSString *> *appleSdkRoots(NSString *platform) {
    NSMutableArray<NSString *> *sdks = [NSMutableArray array];
    const char *sdkroot = getenv("SDKROOT");
    if (sdkroot && *sdkroot) [sdks addObject:@(sdkroot)];
    if ([platform isEqualToString:@"ios"]) {
        [sdks addObject:@"/Applications/Xcode.app/Contents/Developer/Platforms/"
                         "iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"];
    } else if ([platform isEqualToString:@"ios-sim"]) {
        [sdks addObject:@"/Applications/Xcode.app/Contents/Developer/Platforms/"
                         "iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"];
    } else {
        [sdks addObjectsFromArray:@[
            @"/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk",
            @"/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"]];
    }
    return sdks;
}

static NSArray<NSString *> *macosSdkLibDirs(NSString *platform) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *sdk in appleSdkRoots(platform)) {
        NSString *lib = [sdk stringByAppendingPathComponent:@"usr/lib"];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:lib isDirectory:&isDir] && isDir)
            return @[lib, [lib stringByAppendingPathComponent:@"system"]];
    }
    return @[];
}

// The macOS SDK's framework dirs — where `<F>.framework/<F>.tbd` stubs live.
static NSArray<NSString *> *macosSdkFrameworkDirs(NSString *platform) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *sdk in appleSdkRoots(platform)) {
        NSString *fw = [sdk stringByAppendingPathComponent:@"System/Library/Frameworks"];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:fw isDirectory:&isDir] && isDir)
            return @[fw, [sdk stringByAppendingPathComponent:@"System/Library/PrivateFrameworks"]];
    }
    return @[];
}

// Resolve the user's link flags into things the in-house linker can take:
// concrete library PATHS (dylib / .tbd stub / static .a) and raw ld directives.
// Sets *sysLibs when something is genuinely unresolvable, which is the signal
// to fall back to clang rather than build an image missing what was asked for.
//
// Shared by the EXECUTABLE and DYLIB link paths. It used to be inline in the
// executable one, which is why `--emit-lib` silently ignored every -Wl object
// and archive: a library wrapping external C came out the same size whatever
// was passed, and aborted at load on the first wrapped symbol.

// Whether a 64-bit Mach-O object's symbol table names an UNDEFINED external
// `_objc_msgSend…` or `_OBJC_CLASS_$_…`: LC_SYMTAB's nlist_64 entries, an
// undefined one being N_EXT with type N_UNDF. Anything unreadable: no.
static BOOL machoObjectNeedsObjc(NSData *blob) {
    const uint8_t *b = blob.bytes;
    NSUInteger n = blob.length;
    if (n < 32 || *(const uint32_t *)b != 0xFEEDFACFu) return NO;
    uint32_t ncmds = *(const uint32_t *)(b + 16);
    NSUInteger at = 32;
    for (uint32_t c = 0; c < ncmds && at + 8 <= n; c++) {
        uint32_t cmd = *(const uint32_t *)(b + at), size = *(const uint32_t *)(b + at + 4);
        if (cmd == 0x2 && at + 24 <= n) {
            uint32_t symoff = *(const uint32_t *)(b + at + 8), nsyms = *(const uint32_t *)(b + at + 12);
            uint32_t stroff = *(const uint32_t *)(b + at + 16), strsize = *(const uint32_t *)(b + at + 20);
            for (uint32_t k = 0; k < nsyms; k++) {
                NSUInteger e = (NSUInteger)symoff + (NSUInteger)k * 16;
                if (e + 16 > n) return NO;
                uint32_t strx = *(const uint32_t *)(b + e);
                uint8_t type = b[e + 4];
                if ((type & 0x01) == 0 || (type & 0x0E) != 0 || strx >= strsize
                    || (NSUInteger)stroff + strx >= n) continue;
                const char *nm = (const char *)(b + stroff + strx);
                NSUInteger left = n - (stroff + strx);
                if (strnlen(nm, left) == left) continue;
                // `_objc_msgSend`, or clang's per-selector stub `_objc_msgSend$length`.
                if (!strncmp(nm, "_objc_msgSend", 13) || !strncmp(nm, "_OBJC_CLASS_$_", 14)) return YES;
            }
            return NO;
        }
        if (size == 0) return NO;
        at += size;
    }
    return NO;
}

static void resolveUserLinkInputs(XTCommandLineOptions *opts, NSFileManager *fm,
                                  NSMutableArray<NSString *> *userDylibs,
                                  NSMutableArray<NSString *> *linkerRaw,
                                  BOOL *sysLibsOut) {
    BOOL sysLibs = NO;
    NSMutableArray<NSString *> *dylibDirs = [opts.libraryPaths mutableCopy] ?: [NSMutableArray array];
    [dylibDirs addObjectsFromArray:@[@"/usr/local/lib", @"/opt/homebrew/lib", @"/usr/lib"]];
    // For a system library with no on-disk .dylib, fall to the SDK's .tbd stub.
    NSMutableArray<NSString *> *tbdDirs = [opts.libraryPaths mutableCopy] ?: [NSMutableArray array];
    [tbdDirs addObjectsFromArray:macosSdkLibDirs(opts.applePlatform)];
    // Framework search dirs: user -F (from opts.linkerArgs / libraryPaths, if
    // any) then the SDK. `-framework <F>` binds `<F>.framework/<F>.tbd`.
    NSMutableArray<NSString *> *fwDirs = [NSMutableArray array];
    [fwDirs addObjectsFromArray:macosSdkFrameworkDirs(opts.applePlatform)];
    // Full driver-style flag list (NO = not a bare-ld invocation): we want the
    // -l/-framework/-Wl,/-Xlinker set so we can resolve or forward each.
    NSArray<NSString *> *lflags = appendLinkerFlags(opts, NO);  // -l/-framework… + $XTC_LDFLAGS
    for (NSUInteger fi = 0; fi < lflags.count; fi++) {
        NSString *fl = lflags[fi];
        if ([fl hasPrefix:@"-l"] && fl.length > 2) {
            NSString *base = [fl substringFromIndex:2];
            NSString *found = nil;
            NSString *dylib = [NSString stringWithFormat:@"lib%@.dylib", base];
            for (NSString *dir in dylibDirs) {
                NSString *p = [dir stringByAppendingPathComponent:dylib];
                if ([fm fileExistsAtPath:p]) { found = p; break; }
            }
            if (!found) {                      // no real dylib → try an SDK .tbd stub
                NSString *tbd = [NSString stringWithFormat:@"lib%@.tbd", base];
                for (NSString *dir in tbdDirs) {
                    NSString *p = [dir stringByAppendingPathComponent:tbd];
                    if ([fm fileExistsAtPath:p]) { found = p; break; }
                }
            }
            if (!found) {                      // no dylib/.tbd → try a static .a archive
                NSString *ar = [NSString stringWithFormat:@"lib%@.a", base];
                for (NSString *dir in dylibDirs) {
                    NSString *p = [dir stringByAppendingPathComponent:ar];
                    if ([fm fileExistsAtPath:p]) { found = p; break; }
                }
            }
            if (found) [userDylibs addObject:found];   // xtcln-arm64 dispatches by extension
            else { sysLibs = YES; break; }    // genuinely unresolvable → clang
        } else if ([fl isEqualToString:@"-framework"] && fi + 1 < lflags.count) {
            NSString *name = lflags[++fi];     // `-framework <Name>`
            NSString *found = nil;
            NSString *rel = [NSString stringWithFormat:@"%@.framework/%@.tbd", name, name];
            for (NSString *dir in fwDirs) {
                NSString *p = [dir stringByAppendingPathComponent:rel];
                if ([fm fileExistsAtPath:p]) { found = p; break; }
            }
            if (found) [userDylibs addObject:found];
            else { sysLibs = YES; break; }    // no framework .tbd (or umbrella) → clang
        } else if ([fl hasPrefix:@"-L"] || [fl hasPrefix:@"-F"]) {
            continue;                          // search dir (already in the dir lists)
        } else if ([fl isEqualToString:@"-Xlinker"] && fi + 1 < lflags.count) {
            [linkerRaw addObject:lflags[++fi]];   // unwrap `-Xlinker <arg>` → raw ld arg
        } else if ([fl hasPrefix:@"-Wl,"]) {      // `-Wl,a,b,c` → raw ld args a b c
            for (NSString *tok in [[fl substringFromIndex:4] componentsSeparatedByString:@","])
                if (tok.length) [linkerRaw addObject:tok];
        } else {
            // Any other linker directive: forward it raw to the in-house linker
            // rather than falling back to clang. It honours what it understands
            // (e.g. -rpath) and ignores the rest — a dropped flag that mattered
            // is then a fixable xtcln-arm64 bug, not a silent clang divergence.
            [linkerRaw addObject:fl];
        }
    }
    // Bug 068: an ObjC object needs libobjc, and nothing else in the link
    // provides it. `_objc_msgSend` lives in /usr/lib/libobjc.A.dylib; libSystem
    // does NOT re-export it (checked), and clang passes `-lobjc` implicitly for
    // Objective-C while we never did — so the symbol took fallback ordinal 1 and
    // dyld refused at LAUNCH, naming a library that never had it.
    //
    // Added only when something actually references ObjC, so no binary that has
    // none gains a load command. The test reads the FOREIGN objects' symbol
    // tables: xtc emits no `_objc_*` itself, so any such reference arrived in a
    // `-Xlinker foo.o` or an archive, which is exactly what is scanned here.
    if (!sysLibs && (userDylibs.count || opts.applePlatform)) {
        // The test is a scan of the object's BYTES for an ObjC symbol name,
        // rather than a parse: the driver does not link the Mach-O reader, and
        // pulling the whole writer in to answer one yes/no would be a poor
        // trade. Every Mach-O object carries its symbol names as plain text in
        // the string table, so the substring is a faithful signal. A C file
        // that merely contains the literal would add a load command it does not
        // need — harmless, and the alternative costs far more.
        BOOL wantsObjc = NO;
        // The forwarded objects, and the objects an object-only link was
        // given on the line (the port's linkInputs + extra objects).
        NSMutableArray<NSString *> *scan = [linkerRaw mutableCopy];
        for (NSString *inp in opts.inputFiles)
            if ([inp hasSuffix:@".o"]) [scan addObject:inp];
        for (NSString *raw in scan) {
            if (!([raw hasSuffix:@".o"] || [raw hasSuffix:@".a"])) continue;
            NSData *blob = [NSData dataWithContentsOfFile:raw
                                                  options:NSDataReadingMappedIfSafe error:NULL];
            if (!blob.length) continue;
            // An object: its symbol table, for an UNDEFINED ObjC name. The
            // bytes alone matched a compiler whose own sources hold
            // "_objc_msgSend" as a string (every split-built xcc linked
            // libobjc, and the install refused it as an Objective-C build).
            // An archive: still the byte scan.
            if ([raw hasSuffix:@".o"]) {
                if (machoObjectNeedsObjc(blob)) { wantsObjc = YES; break; }
                continue;
            }
            NSData *needle = [@"_OBJC_CLASS_$_" dataUsingEncoding:NSUTF8StringEncoding];
            NSData *needle2 = [@"_objc_msgSend" dataUsingEncoding:NSUTF8StringEncoding];
            if ([blob rangeOfData:needle options:0 range:NSMakeRange(0, blob.length)].location != NSNotFound
             || [blob rangeOfData:needle2 options:0 range:NSMakeRange(0, blob.length)].location != NSNotFound) {
                wantsObjc = YES; break;
            }
        }
        // iOS: the platform shim (xtios.c) reaches NSURLSession through the
        // ObjC runtime, so every iOS image depends on Foundation and libobjc
        // — Foundation after the user's frameworks unless named already.
        if (opts.applePlatform) {
            BOOL haveFoundation = NO;
            for (NSString *p in userDylibs)
                if ([p hasSuffix:@"/Foundation.framework/Foundation.tbd"]) haveFoundation = YES;
            if (!haveFoundation)
                for (NSString *dir in fwDirs) {
                    NSString *p = [dir stringByAppendingPathComponent:@"Foundation.framework/Foundation.tbd"];
                    if ([fm fileExistsAtPath:p]) { [userDylibs addObject:p]; break; }
                }
            wantsObjc = YES;
        }
        if (wantsObjc) {
            // libobjc sits beside the frameworks, in the same SDK.
            for (NSString *fw in fwDirs) {
                NSRange r = [fw rangeOfString:@"/System/Library/"];
                if (r.location == NSNotFound) continue;
                NSString *lib = [[fw substringToIndex:r.location]
                                    stringByAppendingString:@"/usr/lib/libobjc.tbd"];
                if ([fm fileExistsAtPath:lib] && ![userDylibs containsObject:lib]) {
                    [userDylibs addObject:lib];
                    break;
                }
            }
        }
    }
    if (sysLibsOut) *sysLibsOut = sysLibs;
}

// Rewrite the arm64 backend's Mach-O-flavoured asm into ELF for Android/bionic.
// The backend emits one Mach-O convention uniformly — every symbol carries a
// leading `_` (the Mach-O C-symbol prefix), addresses use @PAGE/@PAGEOFF, and
// sections are __TEXT/__DATA — so the transform is mechanical: strip exactly one
// leading underscore from every symbol occurrence (which lines the names up with
// the SAME stub compiled for ELF, where C symbols gain no prefix), rewrite the
// page relocations to the GNU `:lo12:` / `:got:` forms, and remap the sections.
// Static initialisers (`__mod_init_func`) become `.init_array`, which bionic's
// loader runs before main — the same guarantee Mach-O gives.
// Mach-O-flavoured arm64 asm → ELF asm. `shared` additionally makes the result
// linkable as a **shared object**, which a bare rewrite is not:
//
//   * Every `.globl` gains a `.hidden`. In a `.so` a global symbol is
//     PREEMPTIBLE, and lld refuses `adrp`/`add :lo12:` (ADR_PREL_PG_HI21 /
//     ADD_ABS_LO12_NC) and `.quad <sym>` (ABS64) against a preemptible symbol
//     — "recompile with -fPIC". Hidden symbols still link across the objects
//     that make up this library; they simply cannot be interposed, which is
//     what lets lld keep the pc-relative pair and rewrite each vtable `.quad`
//     into an `R_AARCH64_RELATIVE` the loader biases at map time. This is why
//     the same asm links fine as a PIE and as a Mach-O dylib (Mach-O symbols
//     are non-preemptible to begin with) but not as an ELF `.so`.
//   * Every `.comm` becomes a concrete hidden object in `.bss`. A common
//     symbol has no home section, so it is preemptible by construction and no
//     amount of visibility marking fixes it; giving it a definition does.
//     The emitting section is restored afterwards so the surrounding `.data`
//     run is unbroken.
// Drop exactly ONE leading underscore from every symbol, leaving the operand
// syntax (`@PAGE` / `@PAGEOFF`) alone. That is the whole difference between the
// backend's Mach-O symbol names and the ELF ones the Android runtime uses: C's
// `_xtc_alloc` gains an underscore on Darwin and none on ELF, so the backend's
// `__xtc_alloc` and the runtime's `_xtc_alloc` are the same symbol. The
// in-house Android path needs this WITHOUT the dialect rewrite, because it
// feeds XAArm64Assembler, which reads the Mach-O dialect.
static NSString *stripSymbolUnderscoreArm64(NSString *asm_) {
    if (!asm_) return @"";
    NSRegularExpression *strip = [NSRegularExpression
        regularExpressionWithPattern:@"(^|[\\s,\\[])_([A-Za-z_$.])"
                             options:0 error:NULL];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *l in [asm_ componentsSeparatedByString:@"\n"])
        [out addObject:XTRegexReplace(strip, l, @"$1$2")];
    return [out componentsJoinedByString:@"\n"];
}

// machoToElfArm64 lives in link/XTMachOToElfArm64.m now: the arm64 codegen
// TESTS need the same rewrite to run their fixtures under an ELF toolchain,
// and a second copy of it would be free to drift from this one.


// The NativeActivity entry point lives in support/arm64/runtime/android-glue.c,
// with a checked-in assembly translation beside it (glue-android.s, generated by
// gen-glue-android.sh). The clang path compiles the .c; the in-house path
// assembles the .s. ONE source, so the two cannot drift — an inline copy in this
// file was the second definition that would have.

// A Java-package-safe identifier from the output name: lower-case, non-alnum to
// `_`, and never leading with a digit (`9lives` → `_9lives`).


// The in-house Android link: assemble and lay out an aarch64 ELF PIE with NO
// NDK clang and no ld.lld, exactly as the macOS path does for Mach-O and the
// x86_64/arm9 paths do for their ELF. Returns 0 on success, or non-zero to let
// the caller fall back to the clang path.
//
// The input is one translation unit — crt + runtime + the program — because we
// are the whole-program linker. Two spellings have to be reconciled first:
// the backend names symbols the Mach-O way (`__xtc_alloc`) and the runtime the
// ELF way (`_xtc_alloc`), so the program's asm loses one leading underscore;
// and the runtime is NDK-generated, so it arrives in the GNU dialect, which
// XAArm64Assembler normalises. Bionic supplies the rest through DT_NEEDED.

// uxkit/032: the DT_NEEDED list the android ELF writer is handed, as the CSV
// the linker's argv slot takes. The base set is what every Android image is
// expected to name; `--needed` appends. bionic resolves a library's imports
// against its own local group plus the global group and does NOT honour
// RTLD_GLOBAL promotion of an already-loaded library, so a payload that calls
// into a companion .so has to NAME it — which is exactly what the driver's
// post-link addneeded.py was doing by hand.
static NSString *androidNeededCsv(XTCommandLineOptions *opts, NSString *base) {
    NSArray<NSString *> *extra = opts.neededSonames;
    if (extra.count == 0) return base;
    NSMutableArray<NSString *> *all =
        [[base componentsSeparatedByString:@","] mutableCopy];
    for (NSString *n in extra)
        if (n.length && ![all containsObject:n]) [all addObject:n];
    return [all componentsJoinedByString:@","];
}

// The name bionic resolves a library by: its DT_SONAME when it has one, else
// its file name. An android `--emit-lib` records the output's file name as the
// soname, so the two agree for a library used in place; an installed copy may
// carry a versioned file name (libUXKit-1-0.so) under the soname libUXKit.so,
// and naming the file there left dlopen looking for a library that is not in
// the APK (bug 635).
static NSString *androidSonameOf(NSString *path) {
    NSDictionary *info = [XTElfWriter sharedInfoAtPath:path];
    NSString *sn = info[@"soname"];
    return sn.length ? sn : path.lastPathComponent;
}

// The same list with the `.so` libraries the program or library `#import`ed
// after the base set, each by its soname (bug 460). Without them the image had
// no DT_NEEDED for a library it calls into, and bionic had nothing to resolve
// those imports in.
static NSString *androidNeededCsvWithImports(XTCommandLineOptions *opts, NSString *base,
                                             NSArray<NSString *> *neededLibs) {
    NSMutableArray<NSString *> *all =
        [[base componentsSeparatedByString:@","] mutableCopy];
    for (NSString *lib in neededLibs) {
        if (![lib.pathExtension isEqualToString:@"so"]) continue;
        NSString *sn = androidSonameOf(lib);
        if (![all containsObject:sn]) [all addObject:sn];
    }
    return androidNeededCsv(opts, [all componentsJoinedByString:@","]);
}

// A directory, absolute from the working directory and standardised (no `.`,
// `..` or empty component; /private dropped where the rest names the same
// place). As the port's absoluteDir.
static NSString *absoluteDir(NSString *dir) {
    if (!dir.length) dir = @".";
    if (![dir hasPrefix:@"/"])
        dir = [[[NSFileManager defaultManager] currentDirectoryPath] stringByAppendingPathComponent:dir];
    return [dir stringByStandardizingPath];
}

// Whether `dir` (absolute) is one the dynamic loader searches without being
// told: on ELF the C library's directories (/lib, /usr/lib, their lib64 and
// multiarch forms), on Mach-O /usr/lib (#1746). As the port's
// libraryDirIsSystem, which also takes them under the cross sysroot a -l is
// searched in.
static BOOL libraryDirIsSystem(XTTarget *row, NSString *dir) {
    if ([row.exeFormat isEqualToString:@"macho"]) return [dir isEqualToString:@"/usr/lib"];
    NSString *triple = [row.cpu isEqualToString:@"arm64"] ? @"aarch64-linux-gnu" : @"x86_64-linux-gnu";
    NSArray<NSString *> *sys = @[@"/lib", @"/usr/lib", @"/lib64", @"/usr/lib64",
                                 [@"/lib/" stringByAppendingString:triple],
                                 [@"/usr/lib/" stringByAppendingString:triple]];
    return [sys containsObject:dir];
}

// The compiler's own library directories (#1746): its support root (where
// libRuntime is) and its third-party roots ($XCC_3P, <home>/3p, <home>/../3p,
// the OS's standard place). A library under one belongs to the install, not
// to the program, so it is recorded absolute even when the output happens to
// sit above it. As the port's compilerOwnRoots.
static NSArray<NSString *> *compilerOwnRoots(const char *argv0, XTCommandLineOptions *opts) {
    NSMutableArray<NSString *> *roots = [NSMutableArray array];
    const char *env = getenv("XCC_3P");
    if (env && *env) [roots addObject:absoluteDir(@(env))];
    NSString *support = resolveSupportRoot(argv0, opts);
    if (support.length) {
        [roots addObject:absoluteDir(support)];
        NSString *home = [support hasSuffix:@"/lib/xc"]
                             ? [[support stringByDeletingLastPathComponent] stringByDeletingLastPathComponent]
                             : [support stringByDeletingLastPathComponent];
        [roots addObject:absoluteDir([home stringByAppendingPathComponent:@"3p"])];
        [roots addObject:absoluteDir([home stringByAppendingPathComponent:@"../3p"])];
    }
#if defined(_WIN32)
    const char *pf = getenv("ProgramFiles");
    if (pf && *pf) [roots addObject:absoluteDir([[@(pf) stringByAppendingPathComponent:@"xcc"] stringByAppendingPathComponent:@"3p"])];
#else
    [roots addObject:@"/opt/xcc/3p"];
#endif
    return roots;
}

// …as `-own-root <dir>` arguments for the arm64 Mach-O linker, which records
// the LC_RPATHs itself.
// --portable-rpath (#1919): those libraries are recorded as beside the image.
static NSArray<NSString *> *ownRootArgs(const char *argv0, XTCommandLineOptions *opts) {
    NSMutableArray<NSString *> *args = [NSMutableArray array];
    for (NSString *r in compilerOwnRoots(argv0, opts)) [args addObjectsFromArray:@[@"-own-root", r]];
    if (opts.portableRpath) [args addObject:@"-own-root-beside"];
    return args;
}

// --portable-rpath, for libDirEntry (set from the options in main).
static BOOL gPortableRpath;

// Whether the directory `abs` is `root` or under it.
static BOOL dirIsUnder(NSString *abs, NSString *root) {
    if ([abs isEqualToString:root]) return YES;
    return [abs hasPrefix:[root hasSuffix:@"/"] ? root : [root stringByAppendingString:@"/"]];
}

// How the directory of a library at `lib` is recorded in an image's search
// path (#1746), `origin` naming the image's own directory ($ORIGIN, or
// @loader_path): the output's own directory, `origin`; under one of the
// compiler's own roots (`roots`), absolute (with --portable-rpath, `origin`); otherwise under the output's
// directory, relative to the image; one the loader searches anyway, none
// (""); anywhere else, absolute. As the port's libDirEntry.
static NSString *libDirEntry(XTTarget *row, NSString *lib, NSString *outPath, NSString *origin,
                             NSArray<NSString *> *roots) {
    NSString *abs = absoluteDir([lib stringByDeletingLastPathComponent]);
    NSString *od = absoluteDir([(outPath.length ? outPath : @"a.out") stringByDeletingLastPathComponent]);
    if ([abs isEqualToString:od]) return origin;
    for (NSString *r in roots)
        if (dirIsUnder(abs, r)) return gPortableRpath ? origin : abs;
    NSString *pre = [od hasSuffix:@"/"] ? od : [od stringByAppendingString:@"/"];
    if ([abs hasPrefix:pre])
        return [NSString stringWithFormat:@"%@/%@", origin, [abs substringFromIndex:pre.length]];
    if (libraryDirIsSystem(row, abs)) return @"";
    return abs;
}

// An ELF image's DT_RUNPATH entries, on a row that records one (runpath: the
// Linux rows; android images carry none): $ORIGIN, then the directory of each
// shared library in `libs` (the image's DT_NEEDED order: imported xc
// libraries, those its objects import, -l and .so inputs, libRuntime), each
// once. nil when it needs none. One rule for programs and libraries on every
// such row (#1618). As the port's elfRunpath.
static NSArray<NSString *> * _Nullable elfRunpathEntries(XTTarget *row, NSArray<NSString *> *libs,
                                                         NSString *outPath, NSArray<NSString *> *roots) {
    if (!row.runpath) return nil;
    NSMutableArray<NSString *> *rp = [NSMutableArray arrayWithObject:@"$ORIGIN"];
    BOOL any = NO;
    for (NSString *lib in libs) {
        if (![lib hasSuffix:@".so"] && [lib rangeOfString:@".so."].location == NSNotFound) continue;
        any = YES;
        NSString *dir = libDirEntry(row, lib, outPath, @"$ORIGIN", roots);
        if (dir.length && ![rp containsObject:dir]) [rp addObject:dir];
    }
    return any ? rp : nil;
}

// …as one string for the arm64 linker, "-" for none.
static NSString *elfRunpath(XTTarget *row, NSArray<NSString *> *libs, NSString *outPath,
                            NSArray<NSString *> *roots) {
    NSArray<NSString *> *rp = elfRunpathEntries(row, libs, outPath, roots);
    return rp ? [rp componentsJoinedByString:@":"] : @"-";
}

// …as -rpath arguments for the x86-64 linker, which joins them in order.
static void addElfRunpathArgs(NSMutableArray<NSString *> *args, XTTarget *row, NSArray<NSString *> *libs,
                              NSString *outPath, NSArray<NSString *> *roots) {
    for (NSString *e in elfRunpathEntries(row, libs, outPath, roots) ?: @[]) {
        [args addObject:@"-rpath"];
        [args addObject:e];
    }
}

// arm64 Linux: the symbols an executable may import, as a file the linker
// reads (symbol, then a tab, then anything): glibc's (glibc-imports.map), then
// what each library the program links defines. "-" for android, which checks
// nothing, and nil after saying why.
static NSString * _Nullable arm64KnownImportsFile(NSString *support, XTTarget *row,
                                                   NSArray<NSString *> *neededLibs) {
    if (![row.os isEqualToString:@"linux"]) return @"-";
    NSString *map = [NSString stringWithContentsOfFile:
                     [support stringByAppendingPathComponent:@"arm64/glibc-imports.map"]
                                              encoding:NSUTF8StringEncoding error:NULL];
    if (!map) {
        fprintf(stderr, "xcc: error: cannot read arm64/glibc-imports.map from the support tree\n");
        return nil;
    }
    NSMutableString *all = [map mutableCopy];
    for (NSString *lib in neededLibs) {
        if (![lib hasSuffix:@".so"]) continue;
        NSDictionary *info = [XTElfWriter sharedInfoAtPath:lib];
        if (!info) {
            fprintf(stderr, "xcc: error: '%s' is not a readable ELF64 shared object\n", lib.UTF8String);
            return nil;
        }
        for (NSString *n in info[@"defined"]) [all appendFormat:@"\n%@\t%@", n, info[@"soname"]];
    }
    NSString *path = [xtcTempDir() stringByAppendingPathComponent:@"xtc-arm64-known-imports.txt"];
    [all writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return path;
}

// -Wct-audit (#1040, rule 7): each conditional branch and each memory access
// through a computed index left in the final code of every `:constantTime`
// function, one line each on stderr. arm64 and x86-64. The functions are the
// IR's `timing: constant` ones (a SIMD clone, `name$level`, is not the
// source's). As the port's ctAudit.
static BOOL ctAuditGlobalLabel(NSString *raw) {
    NSUInteger n = raw.length;
    if (n < 2 || [raw characterAtIndex:n - 1] != ':') return NO;
    unichar c = [raw characterAtIndex:0];
    return c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z' && c != 'L');
}
static NSString *ctAuditMnemonic(NSString *t) {
    NSUInteger i = 0, n = t.length;
    while (i < n && [t characterAtIndex:i] != ' ' && [t characterAtIndex:i] != '\t') i++;
    return [t substringToIndex:i];
}
static NSString *ctAuditBracket(NSString *t) {
    NSRange lb = [t rangeOfString:@"["];
    if (lb.location == NSNotFound) return nil;
    NSRange rb = [t rangeOfString:@"]" options:0 range:NSMakeRange(lb.location, t.length - lb.location)];
    if (rb.location == NSNotFound) return nil;
    return [t substringWithRange:NSMakeRange(lb.location + 1, rb.location - lb.location - 1)];
}
static NSString *ctAuditArm64(NSString *t) {
    NSString *mn = ctAuditMnemonic(t);
    if ([mn hasPrefix:@"b."] || [mn isEqualToString:@"cbz"] || [mn isEqualToString:@"cbnz"] ||
        [mn isEqualToString:@"tbz"] || [mn isEqualToString:@"tbnz"])
        return [t rangeOfString:@"_dit_"].location != NSNotFound
                   ? @"conditional branch on the CPU (the FEAT_DIT guard)" : @"conditional branch";
    if (![mn hasPrefix:@"ld"] && ![mn hasPrefix:@"st"]) return nil;
    NSString *in = ctAuditBracket(t);
    if (!in) return nil;
    NSRange c = [in rangeOfString:@","];
    if (c.location == NSNotFound) return nil;
    NSString *second = [[in substringFromIndex:c.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (second.length >= 2 && ([second characterAtIndex:0] == 'x' || [second characterAtIndex:0] == 'w') &&
        [second characterAtIndex:1] >= '0' && [second characterAtIndex:1] <= '9')
        return @"memory access at a computed index";
    return nil;
}
static NSString *ctAuditX86(NSString *t) {
    NSString *mn = ctAuditMnemonic(t);
    if (mn.length > 1 && [mn characterAtIndex:0] == 'j' && ![mn isEqualToString:@"jmp"]) return @"conditional branch";
    // lea computes an address and reads nothing. As the port.
    if ([mn isEqualToString:@"lea"]) return nil;
    NSString *in = ctAuditBracket(t);
    if (!in) return nil;
    if ([in rangeOfString:@"*"].location != NSNotFound) return @"memory access at a computed index";
    NSUInteger regs = 0;
    for (NSString *p0 in [in componentsSeparatedByString:@"+"]) {
        NSString *p = [p0 stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (p.length >= 2 && ([p characterAtIndex:0] == 'r' || [p characterAtIndex:0] == 'e') && ![p isEqualToString:@"rip"] &&
            [p characterAtIndex:1] >= 'a' && [p characterAtIndex:1] <= 'z')
            regs++;
        else if (p.length >= 2 && [p characterAtIndex:0] == 'r' && [p characterAtIndex:1] >= '0' && [p characterAtIndex:1] <= '9')
            regs++;
    }
    return regs >= 2 ? @"memory access at a computed index" : nil;
}
static BOOL ctAuditCondBranch(NSString *base) {
    for (NSString *c in @[ @"beq", @"bne", @"bgt", @"bge", @"blt", @"ble", @"bhi", @"bls", @"bcc", @"bcs", @"bpl", @"bmi", @"bvc", @"bvs", @"bhs", @"blo" ])
        if ([base isEqualToString:c]) return YES;
    return NO;
}
static NSString *ctAuditM68k(NSString *t) {
    NSString *mn = ctAuditMnemonic(t);
    NSRange dot = [mn rangeOfString:@"."];
    NSString *base = dot.location == NSNotFound ? mn : [mn substringToIndex:dot.location];
    if (ctAuditCondBranch(base) || [base hasPrefix:@"db"]) return @"conditional branch";
    // (An,Xn) or (pc,Xn): an index register inside the parentheses.
    NSRange open = [t rangeOfString:@"("];
    if (open.location == NSNotFound) return nil;
    NSRange rest = NSMakeRange(open.location, t.length - open.location);
    NSRange close = [t rangeOfString:@")" options:0 range:rest];
    if (close.location == NSNotFound) return nil;
    NSRange comma = [t rangeOfString:@"," options:0 range:rest];
    if (comma.location != NSNotFound && comma.location < close.location) return @"memory access at a computed index";
    return nil;
}
static NSString *ctAuditArm9(NSString *t) {
    NSString *mn = ctAuditMnemonic(t);
    if (ctAuditCondBranch(mn)) return @"conditional branch";
    if (![mn hasPrefix:@"ldr"] && ![mn hasPrefix:@"str"]) return nil;
    NSString *in = ctAuditBracket(t);
    if (!in) return nil;
    NSRange c = [in rangeOfString:@","];
    if (c.location == NSNotFound) return nil;
    NSString *second = [[in substringFromIndex:c.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (second.length >= 2 && [second characterAtIndex:0] == 'r' && [second characterAtIndex:1] >= '0' && [second characterAtIndex:1] <= '9')
        return @"memory access at a computed index";
    return nil;
}
static NSString *ctAudit6502(NSString *t) {
    NSString *mn = ctAuditMnemonic(t);
    for (NSString *c in @[ @"BEQ", @"BNE", @"BCC", @"BCS", @"BMI", @"BPL", @"BVC", @"BVS" ])
        if ([mn isEqualToString:c]) return @"conditional branch";
    // An absolute X- or Y-indexed operand; a pointer's (zp),Y access, its Y a constant, is not listed.
    if (([t hasSuffix:@",X"] || [t hasSuffix:@",Y"]) && [t rangeOfString:@"("].location == NSNotFound)
        return @"memory access at a computed index";
    return nil;
}
static NSString *ctAuditWasm(NSString *t) {
    if ([t isEqualToString:@"if"] || [t hasPrefix:@"if "] || [t hasPrefix:@"(if"] || [t hasPrefix:@"br_if"])
        return @"conditional branch";
    return nil;
}
static NSString *ctAuditFor(NSString *arch, NSString *t) {
    if ([arch isEqualToString:@"arm64"]) return ctAuditArm64(t);
    if ([arch isEqualToString:@"x86_64"] || [arch isEqualToString:@"win64"]) return ctAuditX86(t);
    if ([arch isEqualToString:@"68k"]) return ctAuditM68k(t);
    if ([arch isEqualToString:@"arm9"]) return ctAuditArm9(t);
    if ([arch isEqualToString:@"6502"]) return ctAudit6502(t);
    if ([arch isEqualToString:@"wasm32"]) return ctAuditWasm(t);
    return nil;
}
static void ctAudit(NSString *irText, NSString *prog, NSString *arch) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSString *cur = nil;
    for (NSString *l in [irText componentsSeparatedByString:@"\n"]) {
        if ([l hasPrefix:@"  function "]) {
            NSString *rest = [l substringFromIndex:11];
            NSRange p = [rest rangeOfString:@"("];
            cur = p.location == NSNotFound ? nil : [rest substringToIndex:p.location];
        } else if (cur && [[l stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] isEqualToString:@"timing: constant"]) {
            // A SIMD clone (`name$level`) is audited with the function it copies, each once.
            NSRange dl = [cur rangeOfString:@"$"];
            NSString *nm = dl.location == NSNotFound ? cur : [cur substringToIndex:dl.location];
            if (![names containsObject:nm]) [names addObject:nm];
            cur = nil;
        }
    }
    NSArray<NSString *> *lines = [prog componentsSeparatedByString:@"\n"];
    BOOL wasm = [arch isEqualToString:@"wasm32"];
    for (NSString *name in names) {
        NSString *label = wasm ? [NSString stringWithFormat:@"  (func $%@ ", name]
                               : [NSString stringWithFormat:@"%@%@:", ([arch isEqualToString:@"arm64"] || [arch isEqualToString:@"6502"]) ? @"_" : @"", name];
        // xt6502 names its blocks `_g__bb_entry:`, global in form but the function's own.
        // x86-64 and win64 emit a function with SIMD clones as a dispatcher at its label
        // and its bodies at `g$base:` and `g$avx2:` (elsewhere in the file): each is
        // audited, under its own label, so a clone's vectorised code is listed too.
        NSString *stem = [label substringToIndex:label.length - 1];
        NSString *blocks = [stem stringByAppendingString:@"__"];
        NSString *clones = [stem stringByAppendingString:@"$"];
        for (NSUInteger at = 0; at < lines.count; at++) {
            NSString *head = lines[at];
            NSString *shown = nil;
            if (wasm ? [head hasPrefix:label] : [head isEqualToString:label]) shown = name;
            else if (!wasm && [head hasPrefix:clones] && ctAuditGlobalLabel(head))
                shown = [name stringByAppendingString:[head substringWithRange:NSMakeRange(stem.length, head.length - stem.length - 1)]];
            if (!shown) continue;
            for (NSUInteger j = at + 1; j < lines.count; j++) {
                NSString *raw = lines[j];
                if (wasm ? [raw hasPrefix:@"  (func "] : (ctAuditGlobalLabel(raw) && ![raw hasPrefix:blocks])) break;
                NSString *t = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if (t.length == 0) continue;
                unichar c0 = [t characterAtIndex:0];
                if (c0 == '.' || c0 == '/' || c0 == '#' || c0 == ';' || [t characterAtIndex:t.length - 1] == ':') continue;
                NSString *kind = ctAuditFor(arch, t);
                if (kind) fprintf(stderr, "xcc: ct-audit: %s: %s: %s\n", shown.UTF8String, kind.UTF8String, t.UTF8String);
            }
        }
    }
}

static int linkAndroidSelfHost(const char *argv0, XTCommandLineOptions *opts,
                               NSString *support, NSString *asmPath, NSString *outPath,
                               NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *ln  = resolveSiblingTool(argv0, @"xcc-ln-arm64");
    // The row's runtime, loader and libraries (android's or arm64 Linux's).
    XTTarget *lrow = opts.effectiveTarget;
    NSString *crt = [support stringByAppendingPathComponent:[@"arm64/runtime" stringByAppendingPathComponent:lrow.crt]];
    NSString *rt  = [support stringByAppendingPathComponent:[@"arm64/runtime" stringByAppendingPathComponent:lrow.runtime]];
    if (!ln || ![fm fileExistsAtPath:crt] || ![fm fileExistsAtPath:rt]) {
        if (!opts.quiet)
            fprintf(stderr, "xcc: note: android self-host pieces missing "
                    "(xcc-ln-arm64=%s, crt=%s, rt=%s)\n",
                    ln ? "ok" : "(missing)",
                    [fm fileExistsAtPath:crt] ? "ok" : crt.UTF8String,
                    [fm fileExistsAtPath:rt]  ? "ok" : rt.UTF8String);
        return 1;
    }
    NSString *prog = [NSString stringWithContentsOfFile:asmPath
                                               encoding:NSUTF8StringEncoding error:NULL];
    if (!prog) return 1;
    // NOT renameMainSymbol: there is no C stub here to own `main`. The crt's
    // `_start` calls the program's `main` directly, through __libc_init.
    NSString *stubs   = XTArm64ClassAllocStubs(prog);   // built from the Mach-O names…
    NSString *crtsrc  = [NSString stringWithContentsOfFile:crt encoding:NSUTF8StringEncoding error:NULL];
    NSString *rtsrc   = [NSString stringWithContentsOfFile:rt  encoding:NSUTF8StringEncoding error:NULL];
    if (xcArgsWanted(opts, prog)) {
        crtsrc = crtArm64WithXcArgs(support, crtsrc ?: @"", lrow.crt);
        if (!crtsrc) return 1;
    }
    // libRuntime (owner, 2026-11-03): arm64 Linux and android take the object
    // runtime from it (android from #1642: one runtime per process, an app's
    // and its xc libraries'). As the port.
    NSString *rtLibF = runtimeLibFile(argv0, opts);
    if (rtLibF) {
        prog = XTArm64GuardThroughGot(prog);
        rtsrc = @"";
        if (![neededLibs containsObject:rtLibF]) neededLibs = [neededLibs arrayByAddingObject:rtLibF];
    }
    NSString *combined = [NSString stringWithFormat:@"%@\n%@\n%@\n%@",
        crtsrc, rtsrc,
        stripSymbolUnderscoreArm64(stubs),            // …then stripped with the program
        stripSymbolUnderscoreArm64(prog)];
    NSString *combinedPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-android-selfhost.s"];
    [combined writeToFile:combinedPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    // libc.so covers stdio/malloc/pthread; libm.so the _xm_* wrappers' tail
    // calls; libdl.so is what every Android image is expected to name.
    NSString *known = arm64KnownImportsFile(support, lrow, neededLibs);
    if (!known) return 1;
    int rc = runChild(ln, @[@"--android", @"exe", @"_start", @"-",
                            androidNeededCsvWithImports(opts, [lrow.needed componentsJoinedByString:@","],
                                                        neededLibs),
                            combinedPath, outPath, @"-", lrow.interp ?: @"-",
                            elfRunpath(lrow, neededLibs, outPath, compilerOwnRoots(argv0, opts)), known]);
    if (!opts.verbose) [fm removeItemAtPath:combinedPath error:NULL];
    if (rc == 0 && !opts.quiet)
        fprintf(stderr, "xcc: %s aarch64 ELF (self-hosted, no clang) -> '%s'%s\n",
                [lrow.os isEqualToString:@"android"] ? "android" : lrow.name.UTF8String, outPath.UTF8String,
                [lrow.os isEqualToString:@"android"] ? "  (adb push; run)" : "");
    return rc;
}


// -A android --emit-lib: a real Android shared library (bug 067).
//
// NOT the APK path's `.so`, which is a NativeActivity PAYLOAD: that one links
// the android glue, renames the user's `main` to `xt_main` and exports
// ANativeActivity_onCreate. A library wants none of it — no glue, no crt, its
// own public API exported, a soname and the base DT_NEEDED set.
//
// It used to fall through to the HOST's Mach-O dylib path (android rides the
// arm64 back end, and the android branch lives inside linkArm64Executable,
// which the --emit-lib arm goes around), writing a Mach-O into a `.so`: the
// wrong FILE FORMAT for a target that cannot load one, under a name that said
// otherwise.
static int linkAndroidShared(const char *argv0, XTCommandLineOptions *opts,
                             NSString *asmPath, NSString *outPath,
                             NSString *_Nullable ifaceJson, NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *support = resolveSupportRoot(argv0, opts);
    NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-arm64");
    // The row's runtime and libraries (android's or arm64 Linux's).
    XTTarget *lrow = opts.effectiveTarget;
    NSString *rt = support ? [support stringByAppendingPathComponent:[@"arm64/runtime" stringByAppendingPathComponent:lrow.runtime]] : nil;
    if (!support || !ln || !rt || ![fm fileExistsAtPath:rt]) {
        fprintf(stderr, "xcc: error: -A %s --emit-lib needs the %s runtime "
                        "(xcc-ln-arm64 + support/arm64/runtime/%s)\n",
                [lrow.os isEqualToString:@"android"] ? "android" : lrow.name.UTF8String,
                [lrow.os isEqualToString:@"android"] ? "android" : lrow.name.UTF8String, lrow.runtime.UTF8String);
        return 1;
    }
    NSString *asmText = [NSString stringWithContentsOfFile:asmPath
                                                 encoding:NSUTF8StringEncoding error:NULL] ?: @"";
    // Public API = this module's own `.globl`s, gathered BEFORE the runtime is
    // prepended so the runtime's own globals stay private.
    NSMutableSet<NSString *> *exports = [NSMutableSet set];
    for (NSString *gname in globlNames(asmText))
        [exports addObject:stripSymbolUnderscoreArm64(gname)];

    NSString *rtsrc = [NSString stringWithContentsOfFile:rt encoding:NSUTF8StringEncoding error:NULL] ?: @"";
    // libRuntime: built, it exports the runtime it carries (ELF names as they
    // are); a library that takes it links none of its own. As the port.
    if (opts.emitRuntime) {
        rtsrc = runtimeForLibRuntime(rtsrc);
        for (NSString *gname in globlNames(rtsrc))
            [exports addObject:gname];
    } else {
        NSString *rtLibF = runtimeLibFile(argv0, opts);
        if (rtLibF) {
            asmText = XTArm64GuardThroughGot(asmText);
            rtsrc = @"";
            if (![neededLibs containsObject:rtLibF]) neededLibs = [neededLibs arrayByAddingObject:rtLibF];
        }
    }
    NSString *combined = [NSString stringWithFormat:@"%@\n%@\n%@",
        rtsrc,
        stripSymbolUnderscoreArm64(XTArm64ClassAllocStubs(asmText)),
        stripSymbolUnderscoreArm64(asmText)];
    NSString *tmp = xtcTempDir();
    // Written AS IS, exactly as the APK's .so link does. machoToElfArm64Ex is
    // for the CLANG path only: the in-house assembler takes the back end's
    // Mach-O flavour natively, and rt-android.s is already ELF-flavoured
    // (generated by the NDK clang). Running the converter over the pair strips
    // the runtime's labels and adrp operands while leaving its `:lo12:` ones
    // alone, which turns a self-consistent file into `adrp x20, xt_threads_active`
    // paired with `:lo12:_xt_threads_active` — a symbol that then exists nowhere.
    NSString *elfPath = [tmp stringByAppendingPathComponent:@"xtc-android-lib.s"];
    [combined writeToFile:elfPath atomically:YES
                 encoding:NSUTF8StringEncoding error:NULL];
    NSString *exportsPath = [tmp stringByAppendingPathComponent:@"xtc-android-lib-exports.txt"];
    [[[exports allObjects] componentsJoinedByString:@"\n"] writeToFile:exportsPath
        atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    // The interface rides in a `.xtc.iface` section, as on the other ELF
    // targets, so a client's `#import <Lib>` reads it out of the library.
    NSString *ifacePath = @"-";
    if (ifaceJson.length) {
        ifacePath = [tmp stringByAppendingPathComponent:@"xtc-android-lib-iface.json"];
        [ifaceJson writeToFile:ifacePath atomically:YES
                      encoding:NSUTF8StringEncoding error:NULL];
    }

    NSString *soname = outPath.lastPathComponent;
    int rc = runChild(ln, @[@"--android", @"so", soname, exportsPath,
                            androidNeededCsvWithImports(opts, [lrow.needed componentsJoinedByString:@","],
                                                        neededLibs),
                            elfPath, outPath, ifacePath, @"-", elfRunpath(lrow, neededLibs, outPath, compilerOwnRoots(argv0, opts))]);
    const char *tname = [lrow.os isEqualToString:@"android"] ? "android" : lrow.name.UTF8String;
    if (rc != 0) {
        fprintf(stderr, "xcc: error: %s shared-library link failed\n", tname);
        return 1;
    }
    if (!opts.quiet)
        fprintf(stderr, "xcc: %s aarch64 shared library -> '%s'  (soname %s)\n",
                tname, outPath.UTF8String, soname.UTF8String);
    return 0;
}

static int linkAndroidExecutable(const char *argv0, XTCommandLineOptions *opts,
                                 NSString *asmPath, NSString *outPath,
                                 NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *support = resolveSupportRoot(argv0, opts);
    if (support && useSelfHost(opts)) {
        int rc = linkAndroidSelfHost(argv0, opts, support, asmPath, outPath, neededLibs);
        if (rc == 0) return 0;
        if (!clangFallbackAllowed())
            return clangFallbackRefused("android in-house link");
        warnToolchainFallback(opts, "this android executable",
                              "the in-house link failed and XTC_ALLOW_CLANG_FALLBACK is set");
    }
    (void)fm; (void)neededLibs;
    return androidClangRefused();
}


// ─────────────────────────────────────────────────────────────────────────────
// -A android --emit-apk: an installable NativeActivity APK.
//
// Same compiler output as the ELF path, packaged differently. The program is
// linked as `lib<name>.so` (NOT an executable) because that is what a
// NativeActivity loads; its entry point is `android_main`, supplied by the glue
// below, which calls the renamed user `xt_main`. stdout/stderr are dup'd onto a
// pipe drained by a thread into logcat, so the UNCHANGED runtime's printf is
// visible without the library knowing it is on Android at all.
// ─────────────────────────────────────────────────────────────────────────────

// The NativeActivity entry point lives in support/arm64/runtime/android-glue.c,
// with a checked-in assembly translation beside it (glue-android.s, generated by
// gen-glue-android.sh). The clang path compiles the .c; the in-house path
// assembles the .s. ONE source, so the two cannot drift — an inline copy in this
// file was the second definition that would have.

// A Java-package-safe identifier from the output name: lower-case, non-alnum to
// `_`, and never leading with a digit (`9lives` → `_9lives`).
static NSString *androidSafeName(NSString *base) {
    NSMutableString *m = [NSMutableString string];
    for (NSUInteger i = 0; i < base.length; i++) {
        unichar c = [base characterAtIndex:i];
        if (c >= 'A' && c <= 'Z') c = (unichar)(c - 'A' + 'a');
        [m appendFormat:@"%C", (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ? c : (unichar)'_'];
    }
    if (m.length == 0) [m setString:@"app"];
    unichar f = [m characterAtIndex:0];
    if (f >= '0' && f <= '9') [m insertString:@"_" atIndex:0];
    return m;
}


// The debug signing key, generated ONCE and cached under ~/.xcc.
//
// Android will not install an unsigned package, and its only interest in the
// certificate is identity — two packages are "the same app" when the signing
// certificate matches. So a debug key needs no authority, only stability:
// generated on first use and reused after, exactly as the SDK's debug keystore
// behaves, but with no JDK and no `keytool` involved.
//
// Returned as @{@"n","e","d","cert"}. NOT for release: a release build should
// be signed with the developer's own key.
static NSDictionary *_Nullable androidDebugKey(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@".xcc"];
    NSString *path = [dir stringByAppendingPathComponent:@"android-debug.key"];
    NSDictionary *have = [NSDictionary dictionaryWithContentsOfFile:path];
    if (have[@"n"] && have[@"e"] && have[@"d"] && have[@"cert"]) {
        // Backfill the raw sidecar for a cache made before it existed, so the
        // xtc driver can sign with the key this one already uses.
        NSString *rawPath = [path stringByAppendingPathExtension:@"raw"];
        if (![fm fileExistsAtPath:rawPath]) {
            NSMutableData *raw = [NSMutableData data];
            [raw appendBytes:"XKEY1" length:5];
            for (NSString *f in @[@"n", @"e", @"d", @"cert"]) {
                NSData *v = have[f];
                uint32_t n32 = (uint32_t)v.length;
                for (int i = 0; i < 4; i++) { uint8_t b = (uint8_t)(n32 >> (8*i)); [raw appendBytes:&b length:1]; }
                [raw appendData:v];
            }
            [raw writeToFile:rawPath atomically:YES];
            [fm setAttributes:@{NSFilePosixPermissions: @0600} ofItemAtPath:rawPath error:NULL];
        }
        return have;
    }

    if (!getenv("XTC_QUIET_KEYGEN"))
        fprintf(stderr, "xcc: generating a debug signing key (once) -> %s\n", path.UTF8String);
    NSDictionary<NSString *, NSData *> *k = [XTCrypto rsaGenerateKeyOfBits:2048];
    if (!k) {
        fprintf(stderr, "xcc: error: cannot generate a signing key (no /dev/urandom?)\n");
        return nil;
    }
    NSError *err = nil;
    NSData *cert = [XTApkSign selfSignedCertificateWithModulus:k[@"n"]
                                                publicExponent:k[@"e"]
                                               privateExponent:k[@"d"]
                                                    commonName:@"xc debug"
                                                         error:&err];
    if (!cert) {
        fprintf(stderr, "xcc: error: cannot build the debug certificate: %s\n",
                err.localizedDescription.UTF8String);
        return nil;
    }
    NSDictionary *out = @{ @"n": k[@"n"], @"e": k[@"e"], @"d": k[@"d"], @"cert": cert };
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    [out writeToFile:path atomically:YES];
    // ...and the same key in a RAW form the xtc driver can read. A plist needs a
    // plist parser, which the port has no business growing to sign a package;
    // this is four length-prefixed blobs. Written beside the plist rather than
    // replacing it, so an existing cache keeps working and both drivers sign
    // with the SAME key — a package rebuilt by either one keeps its identity,
    // which is what `adb install -r` requires.
    NSMutableData *raw = [NSMutableData data];
    [raw appendBytes:"XKEY1" length:5];
    for (NSString *f in @[@"n", @"e", @"d", @"cert"]) {
        NSData *v = out[f];
        uint32_t n32 = (uint32_t)v.length;
        for (int i = 0; i < 4; i++) { uint8_t b = (uint8_t)(n32 >> (8*i)); [raw appendBytes:&b length:1]; }
        [raw appendData:v];
    }
    NSString *rawPath = [path stringByAppendingPathExtension:@"raw"];
    [raw writeToFile:rawPath atomically:YES];
    [fm setAttributes:@{NSFilePosixPermissions: @0600} ofItemAtPath:rawPath error:NULL];
    // The private key is readable only by its owner, as an ssh key would be.
    [fm setAttributes:@{NSFilePosixPermissions: @0600} ofItemAtPath:path error:NULL];
    return out;
}

static int linkAndroidApk(const char *argv0, XTCommandLineOptions *opts,
                          NSString *asmPath, NSString *outPath,
                          NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *support = resolveSupportRoot(argv0, opts);
    if (!support) return 1;
    // No SDK. aapt2 / zipalign / apksigner / android.jar were all replaced by
    // XTApkWriter and XTApkSign, so `--emit-apk` needs nothing installed beyond
    // this compiler — which is what THE RULE asks for. The glue
    // and the runtime are checked in; only the CLANG FALLBACK below still wants
    // an NDK, and only when the in-house link is refused.
    NSString *base  = [outPath.lastPathComponent stringByDeletingPathExtension];
    NSString *name  = androidSafeName(base);
    NSString *pkg   = opts.bundleId ?: [@"org.compile_xc." stringByAppendingString:name];   // --bundle-id (#1216)
    NSString *tmp   = xtcTempDir();
    NSString *stage = [tmp stringByAppendingPathComponent:@"apk"];
    NSString *libDir = [stage stringByAppendingPathComponent:@"lib/arm64-v8a"];
    [fm removeItemAtPath:stage error:NULL];
    [fm createDirectoryAtPath:libDir withIntermediateDirectories:YES attributes:nil error:NULL];

    // ── the program, as a shared object ───────────────────────────────────
    // The .so has no `main`: the user's is renamed `xt_main` and the glue's
    // ANativeActivity_onCreate is the entry the framework dlsym()s.
    NSString *asmText = [NSString stringWithContentsOfFile:asmPath
                                                  encoding:NSUTF8StringEncoding error:NULL];
    NSString *renamed = asmText ? renameMainSymbol(asmText) : @"";
    NSString *soPath = [libDir stringByAppendingPathComponent:
        [NSString stringWithFormat:@"lib%@.so", name]];
    int rc = 1;
    NSString *elfPath = nil, *stubPath = nil, *exportsPath = nil;

    NSString *ln     = resolveSiblingTool(argv0, @"xcc-ln-arm64");
    NSString *rt     = [support stringByAppendingPathComponent:@"arm64/runtime/rt-android.s"];
    NSString *glueS  = [support stringByAppendingPathComponent:@"arm64/runtime/glue-android.s"];
    BOOL inHouse = useSelfHost(opts) && ln
                && [fm fileExistsAtPath:rt] && [fm fileExistsAtPath:glueS];
    // An app that took libRuntime (#1642) shares it with its xc libraries: the
    // runtime is the library's, needed beside the payload in the APK. As the port.
    NSString *rtLibF = runtimeLibFile(argv0, opts);
    if (rtLibF) {
        renamed = XTArm64GuardThroughGot(renamed);
        if (![neededLibs containsObject:rtLibF]) neededLibs = [neededLibs arrayByAddingObject:rtLibF];
    }
    if (inHouse) {
        // Same shape as the executable's in-house link, minus the crt (a .so has
        // no entry point) and plus the glue.
        NSString *rtsrc  = rtLibF ? @"" : [NSString stringWithContentsOfFile:rt encoding:NSUTF8StringEncoding error:NULL];
        NSString *gsrc   = [NSString stringWithContentsOfFile:glueS encoding:NSUTF8StringEncoding error:NULL];
        NSString *combined = [NSString stringWithFormat:@"%@\n%@\n%@\n%@",
            gsrc, rtsrc,
            stripSymbolUnderscoreArm64(XTArm64ClassAllocStubs(renamed)),
            stripSymbolUnderscoreArm64(renamed)];
        elfPath = [tmp stringByAppendingPathComponent:@"xtc-android-so.s"];
        [combined writeToFile:elfPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        // ONE export. Everything else stays internal to the library, which is
        // what lets the writer resolve it all at link time.
        exportsPath = [tmp stringByAppendingPathComponent:@"xtc-android-exports.txt"];
        {
            NSMutableString *exp = [NSMutableString stringWithString:@"ANativeActivity_onCreate\n"];
            if (opts.ipcService.length || opts.ipcPeer.length)
                // JNI escapes "_" in the package name (org.compile_xc) as "_1".
                [exp appendString:@"Java_org_compile_1xc_XcIPCService_nativeStart\n"
                                     "Java_org_compile_1xc_XcIPCService_nativeBind\n"
                                     "Java_org_compile_1xc_XcIPC_nativeConnected\n"
                                     "Java_org_compile_1xc_XcIPC_nativeDisconnected\n"];
            [exp writeToFile:exportsPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        rc = runChild(ln, @[@"--android", @"so",
                            [NSString stringWithFormat:@"lib%@.so", name],
                            exportsPath,
                            // With the libraries the program `#import`s, as the
                            // --emit-lib image names them: an app built against an
                            // installed library recorded no DT_NEEDED for it and
                            // failed at dlopen, "cannot locate symbol UXView$vtbl"
                            // (bug 635).
                            androidNeededCsvWithImports(opts,
                                (opts.ipcService.length || opts.ipcPeer.length)
                                    ? @"libc.so,libm.so,libdl.so,liblog.so,libandroid.so,libbinder_ndk.so"
                                    : @"libc.so,libm.so,libdl.so,liblog.so,libandroid.so",
                                neededLibs),
                            elfPath, soPath]);
        if (rc != 0 && !clangFallbackAllowed())
            return clangFallbackRefused("android in-house --emit-apk link");
    }
    if (rc != 0) return androidClangRefused();

    // ── the package ───────────────────────────────────────────────────────
    // Built here rather than shelled out to aapt2 / zip / zipalign: an APK is
    // a ZIP with a compiled manifest, and none of that is compilation — it is
    // a second toolchain the user would have to install for a file this
    // compiler has already finished. See XTApkWriter.
    NSData *soData = [NSData dataWithContentsOfFile:soPath];
    if (!soData) { fprintf(stderr, "xcc: error: cannot read '%s'\n", soPath.UTF8String); return 1; }
    // An optional committed classes.dex rides at the archive ROOT (uxkit/031).
    // The manifest's hasCode follows its presence: with hasCode="false" ART
    // skips classes.dex entirely, which is indistinguishable from a dex that
    // failed to load and cost the android-bridge spike its first launch.
    NSData *dexData = nil;
    if (opts.withDex) {
        dexData = [NSData dataWithContentsOfFile:opts.withDex];
        if (!dexData) {
            fprintf(stderr, "xcc: error: cannot read --with-dex '%s'\n",
                    opts.withDex.UTF8String);
            return 1;
        }
    }
    // --ipc-service / --ipc-peer: the fixed bootstrap dex (its Java source
    // and build script are in support/android/ipc/). classes.dex, or
    // classes2.dex beside a --with-dex one.
    NSData *ipcDex = nil;
    if (opts.ipcService.length || opts.ipcPeer.length) {
        NSString *ipcDexPath = [support stringByAppendingPathComponent:@"android/ipc/xc-ipc.dex"];
        ipcDex = [NSData dataWithContentsOfFile:ipcDexPath];
        if (!ipcDex) {
            fprintf(stderr, "xcc: error: cannot read '%s'\n", ipcDexPath.UTF8String);
            return 1;
        }
    }
    // uxkit/032: an extra prebuilt .so beside the payload, and which of the two
    // the system loads. The Android UI driver packages an NDK-built shim whose
    // onCreate runs FIRST — it stashes the activity and VM, loads the bridge
    // dex, then dlopens the payload and delegates — so `android.app.lib_name`
    // has to name the shim, not the payload it defaults to.
    NSMutableArray<NSDictionary *> *extraLibs = [NSMutableArray array];
    for (NSString *withLib in opts.withLibs) {
        NSData *extraLib = [NSData dataWithContentsOfFile:withLib];
        if (!extraLib) {
            fprintf(stderr, "xcc: error: cannot read --with-lib '%s'\n",
                    withLib.UTF8String);
            return 1;
        }
        // Android loads by soname from lib/<abi>/, so the stored name has to be
        // the library's own `lib<X>.so`: its DT_SONAME when it has one (an
        // installed libUXKit-1-0.so is loaded as libUXKit.so, bug 635), else
        // the file's name — not a renamed copy of it.
        NSString *bn = androidSonameOf(withLib);
        if (![bn hasPrefix:@"lib"] || ![bn hasSuffix:@".so"]) {
            fprintf(stderr, "xcc: error: --with-lib '%s' must be named lib<name>.so "
                            "— Android resolves it from lib/arm64-v8a/ by that name\n",
                    bn.UTF8String);
            return 1;
        }
        NSString *entry = [NSString stringWithFormat:@"lib/arm64-v8a/%@", bn];
        for (NSDictionary *e in extraLibs)
            if ([e[@"name"] isEqualToString:entry]) {
                fprintf(stderr, "xcc: error: --with-lib names %s twice\n", bn.UTF8String);
                return 1;
            }
        [extraLibs addObject:@{@"name": entry, @"data": extraLib}];
    }
    // …and libRuntime.so, when the app took it and no --with-lib gave one. As the port.
    if (rtLibF) {
        NSString *rtEntry = @"lib/arm64-v8a/libRuntime.so";
        BOOL given = NO;
        for (NSDictionary *e in extraLibs) if ([e[@"name"] isEqualToString:rtEntry]) given = YES;
        if (!given) {
            NSData *rtData = [NSData dataWithContentsOfFile:rtLibF];
            if (!rtData) { fprintf(stderr, "xcc: error: cannot read '%s'\n", rtLibF.UTF8String); return 1; }
            [extraLibs addObject:@{@"name": rtEntry, @"data": rtData}];
        }
    }
    NSString *manifestLib = opts.libName.length ? opts.libName : name;
    int minSdk = opts.minSdk > 0 ? opts.minSdk : ((opts.ipcService.length || opts.ipcPeer.length) ? 29 : 24);
    if (opts.ipcService.length && ![opts.ipcService isEqualToString:pkg]) {
        fprintf(stderr, "xcc: error: --ipc-service '%s' must be this APK's package '%s' (set --bundle-id to match)\n",
                opts.ipcService.UTF8String, pkg.UTF8String);
        return 1;
    }
    // A client of the APK's own service (one APK, the service in its :ipc
    // process) names its own package as the peer as well as the service.
    if (opts.ipcPeer.length && [opts.ipcPeer isEqualToString:pkg] && !opts.ipcService.length) {
        fprintf(stderr, "xcc: error: --ipc-peer '%s' is this APK's own package: a client of its own service needs --ipc-service '%s' too\n",
                opts.ipcPeer.UTF8String, pkg.UTF8String);
        return 1;
    }
    if ((opts.ipcService.length || opts.ipcPeer.length) && minSdk < 29) {
        fprintf(stderr, "xcc: error: --ipc-service and --ipc-peer need minSdk 29 or later (AIBinder)\n");
        return 1;
    }
    for (NSString *m in opts.manifestAttrs) {
        NSString *err = [XTApkWriter manifestAttrError:m];
        if (err) {
            fprintf(stderr, "xcc: error: %s\n", err.UTF8String);
            return 1;
        }
    }
    NSMutableArray<NSString *> *perms = [NSMutableArray array];
    for (NSString *pn in opts.usesPermissions) {
        NSString *full = [XTApkWriter permissionName:permissionBase(pn)];
        if (!full) {
            fprintf(stderr, "xcc: error: --uses-permission wants a permission name, not '%s'\n", pn.UTF8String);
            return 1;
        }
        [perms addObject:full];
    }
    // --manifest-fragment (#1671): each file's elements, inside <application>.
    NSMutableArray<XTApkFragElem *> *frags = [NSMutableArray array];
    if (opts.manifestFragments.count) {
        NSMutableArray<NSString *> *fragFiles = [NSMutableArray array];
        for (NSString *fp in opts.manifestFragments) {
            NSString *text = [NSString stringWithContentsOfFile:fp encoding:NSUTF8StringEncoding error:NULL];
            if (!text) {
                fprintf(stderr, "xcc: error: cannot read --manifest-fragment '%s'\n", fp.UTF8String);
                return 1;
            }
            NSString *err = nil;
            NSArray<XTApkFragElem *> *roots = [XTApkFragment readFragment:text file:fp error:&err];
            if (!roots) {
                fprintf(stderr, "xcc: error: %s\n", err.UTF8String);
                return 1;
            }
            for (XTApkFragElem *e in roots) { [frags addObject:e]; [fragFiles addObject:fp]; }
        }
        NSString *tableText = [NSString stringWithContentsOfFile:[support stringByAppendingPathComponent:@"arm64/android-attrs.txt"]
                                                        encoding:NSUTF8StringEncoding error:NULL];
        if (!tableText) {
            fprintf(stderr, "xcc: error: --manifest-fragment needs arm64/android-attrs.txt in the support directory\n");
            return 1;
        }
        NSString *err = [XTApkFragment encodeFragments:frags files:fragFiles package:pkg
                                                 table:[XTApkFragment attrTable:tableText]];
        if (err) {
            fprintf(stderr, "xcc: error: %s\n", err.UTF8String);
            return 1;
        }
    }
    NSData *axml = [XTApkWriter binaryManifestForPackage:pkg libName:manifestLib appLib:name
                                                   label:base minSdk:minSdk targetSdk:35
                                                 hasCode:(dexData != nil || ipcDex != nil)
                                                  extras:opts.manifestAttrs ?: @[]
                                             permissions:perms
                                               fragments:frags
                                              ipcService:opts.ipcService
                                                 ipcPeer:opts.ipcPeer];
    // The native library is aligned to 4 KB so the loader can map it straight
    // out of the package; the manifest is read, not mapped, so it needs none.
    NSMutableArray<NSDictionary *> *entries = [@[
        @{@"name": @"AndroidManifest.xml", @"data": axml},
        @{@"name": [NSString stringWithFormat:@"lib/arm64-v8a/lib%@.so", name],
          @"data": soData},
    ] mutableCopy];
    [entries addObjectsFromArray:extraLibs];
    if (dexData) [entries addObject:@{@"name": @"classes.dex", @"data": dexData}];
    if (ipcDex) [entries addObject:@{@"name": (dexData ? @"classes2.dex" : @"classes.dex"), @"data": ipcDex}];
    NSData *apkUnsigned = [XTApkWriter zipWithEntries:entries
                                            alignment:4096 alignSuffix:@".so"];
    NSString *unaligned = [tmp stringByAppendingPathComponent:@"xtc-unsigned.apk"];
    [fm removeItemAtPath:unaligned error:NULL];
    if (![apkUnsigned writeToFile:unaligned atomically:YES]) {
        fprintf(stderr, "xcc: error: cannot write the package\n"); return 1;
    }
    [fm removeItemAtPath:outPath error:NULL];
    if (![apkUnsigned writeToFile:outPath atomically:YES]) {
        fprintf(stderr, "xcc: error: cannot write '%s'\n", outPath.UTF8String); return 1;
    }
    NSString *manifest = unaligned;   // nothing else to clean up
    // ── the signature ─────────────────────────────────────────────────────
    // APK Signature Scheme v2, in-house. v1 (JAR signing) would not do: Android
    // 11 and later reject a package whose targetSdk is 30+ when it carries only
    // a v1 signature, and this one targets 35.
    NSDictionary *key = androidDebugKey();
    if (!key) return 1;
    NSError *sErr = nil;
    NSData *signed_ = [XTApkSign signedApkFromUnsigned:apkUnsigned
                                               certDer:key[@"cert"]
                                               modulus:key[@"n"]
                                        publicExponent:key[@"e"]
                                       privateExponent:key[@"d"]
                                                 error:&sErr];
    if (!signed_) {
        fprintf(stderr, "xcc: error: signing failed: %s\n",
                sErr.localizedDescription.UTF8String);
        return 1;
    }
    if (![signed_ writeToFile:outPath atomically:YES]) {
        fprintf(stderr, "xcc: error: cannot write '%s'\n", outPath.UTF8String);
        return 1;
    }

    if (!opts.verbose) {
        for (NSString *p in @[elfPath ?: @"", stubPath ?: @"",
                              exportsPath ?: @"", manifest, unaligned])
            if (p.length) [fm removeItemAtPath:p error:NULL];
        [fm removeItemAtPath:stage error:NULL];
    }
    if (!opts.quiet)
        fprintf(stderr, "xcc: android APK -> '%s'  (adb install -r %s; "
                        "adb shell am start -n %s/android.app.NativeActivity; "
                        "adb logcat -s xcapp)\n",
                outPath.UTF8String, outPath.UTF8String, pkg.UTF8String);
    return 0;
}

static int linkArm64Executable(const char *argv0, XTCommandLineOptions *opts,
                               NSString *asmPath, NSString *outPath,
                               NSArray<NSString *> *neededLibs) {
    if (opts.androidTarget)
        return opts.emitApk ? linkAndroidApk(argv0, opts, asmPath, outPath, neededLibs)
                            : linkAndroidExecutable(argv0, opts, asmPath, outPath, neededLibs);
    // arm64 Linux: the same in-house ELF link as android's, with the row's
    // runtime, loader and libraries (the target table); no vendor fallback.
    if ([opts.effectiveTarget.exeFormat isEqualToString:@"elf-pie"]) {
        NSString *sup = resolveSupportRoot(argv0, opts);
        if (!sup) {
            fprintf(stderr, "xcc: error: cannot locate support/ (set XTC_HOME)\n");
            return 1;
        }
        return linkAndroidSelfHost(argv0, opts, sup, asmPath, outPath, neededLibs);
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *support = resolveSupportRoot(argv0, opts);
    if (!support) {
        fprintf(stderr, "xcc: error: cannot locate support/ (set XTC_HOME) — "
                "needed for the arm64 host runtime\n");
        return 1;
    }

    // ── --self-host: assemble + link + sign entirely in-house (no clang) ──
    // Handles xtc `#import <Lib>` dylibs natively (passed to xtcln-arm64, which
    // inspects each for its exports and binds against it) AND user `-l<name>`
    // libraries that resolve to a real `lib<name>.dylib` on disk — xtcln-arm64's
    // Mach-O reader parses any arm64 dylib's install name + exports, so it can bind
    // against a third-party dylib exactly as it does an xtc one. What it can't
    // resolve in-house forces the clang fallback: a `-framework`/`-Xlinker`/`-Wl,`
    // directive, or an `-l<name>` that exists only as a `.tbd`/shared-cache/static
    // library (no real .dylib file — e.g. a system framework). This keeps
    // --self-host a strict improvement: anything it can't handle degrades to
    // exactly the clang path, never worse (a failed in-house link retries too).
    NSMutableArray<NSString *> *userDylibs = [NSMutableArray array];
    NSMutableArray<NSString *> *linkerRaw = [NSMutableArray array];   // forwarded ld directives
    BOOL sysLibs = NO;
    resolveUserLinkInputs(opts, fm, userDylibs, linkerRaw, &sysLibs);
    // ── -c: compile to a relocatable object and stop ──────────────────────
    // The object carries the MODULE and nothing else: its own code plus its
    // per-class allocators. Deliberately NOT crt/rt — the runtime belongs to
    // the final link, and baking it into every object would collide the moment
    // two of them met. Unresolved references stay unresolved, as relocations.
    // Stage 1 of private:docs/Design/separate-compilation.md.
    if (opts.compileOnly) {
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-arm64");
        if (!ln) {
            fprintf(stderr, "xcc: error: -c needs xcc-ln-arm64 (not found)\n");
            return 1;
        }
        NSString *prog = [NSString stringWithContentsOfFile:asmPath
                                                   encoding:NSUTF8StringEncoding error:NULL];
        NSString *combined = [NSString stringWithFormat:@"%@\n%@",
                              XTArm64ClassAllocStubs(prog), prog ?: @""];
        NSString *objAsm = [xtcTempDir() stringByAppendingPathComponent:@"xtc-c-object.s"];
        [combined writeToFile:objAsm atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSMutableArray<NSString *> *objArgs = [@[@"--object", objAsm, opts.outputPath] mutableCopy];
        if (opts.applePlatform)
            [objArgs addObjectsFromArray:@[@"-platform", opts.applePlatform]];
        int rc = runChild(ln, objArgs);
        if (rc == 0 && !opts.quiet)
            fprintf(stderr, "xcc: arm64 object -> '%s'\n", opts.outputPath.UTF8String);
        return rc;
    }

    if (useSelfHost(opts) && !sysLibs) {
        NSString *ln  = resolveSiblingTool(argv0, @"xcc-ln-arm64");
        NSString *crt = [support stringByAppendingPathComponent:@"arm64/runtime/crt-macos.s"];
        NSString *rt  = [support stringByAppendingPathComponent:@"arm64/runtime/rt-macos.s"];
        if (!ln || ![fm fileExistsAtPath:crt] || ![fm fileExistsAtPath:rt]) {
            fprintf(stderr, "xcc: error: self-host tools missing (xtcln-arm64=%s, crt=%s, rt=%s)\n",
                    ln ? ln.UTF8String : "(missing)", crt.UTF8String, rt.UTF8String);
            return 1;
        }
        NSString *prog   = [NSString stringWithContentsOfFile:asmPath encoding:NSUTF8StringEncoding error:NULL];
        NSString *crtsrc = [NSString stringWithContentsOfFile:crt     encoding:NSUTF8StringEncoding error:NULL];
        NSString *rtsrc  = [NSString stringWithContentsOfFile:rt      encoding:NSUTF8StringEncoding error:NULL];
        if (xcArgsWanted(opts, prog)) {
            crtsrc = crtArm64WithXcArgs(support, crtsrc ?: @"", @"crt-macos.s");
            if (!crtsrc) return 1;
        }
        // libRuntime (owner, 2026-11-03): the object runtime from the
        // target's library, none of the program's own. As the port.
        NSString *rtLibF = runtimeLibFile(argv0, opts);
        if (rtLibF) {
            rtsrc = @"";
            if (prog) prog = XTArm64GuardThroughGot(prog);
            if (![neededLibs containsObject:rtLibF]) neededLibs = [neededLibs arrayByAddingObject:rtLibF];
        }
        // The iOS platform shim (support/ios/runtime, iOS.md stage 4) rides
        // after the runtime, in the simulator or device flavour.
        if (opts.applePlatform) {
            NSString *ios = [support stringByAppendingPathComponent:
                             [opts.applePlatform isEqualToString:@"ios-sim"]
                                 ? @"ios/runtime/xtios-sim.s" : @"ios/runtime/xtios.s"];
            NSString *iossrc = [NSString stringWithContentsOfFile:ios encoding:NSUTF8StringEncoding error:NULL];
            if (!iossrc.length) {
                fprintf(stderr, "xcc: error: the iOS runtime shim %s is missing\n", ios.UTF8String);
                return 1;
            }
            rtsrc = [NSString stringWithFormat:@"%@\n%@", rtsrc, iossrc];
        }
        // A CHECKED build links the reporter too. Its own translation unit,
        // built with different flags (frame pointers, -O0), and linked ONLY
        // here — an ordinary build carries none of it.
        NSString *chksrc = @"";
        // A row with no checked runtime takes its checks from Checked.xc (#475).
        if (opts.boundsReport && opts.effectiveTarget.checkedRuntime.length) {
            NSString *chk = [support stringByAppendingPathComponent:
                             [@"arm64/runtime" stringByAppendingPathComponent:opts.effectiveTarget.checkedRuntime]];
            chksrc = [NSString stringWithContentsOfFile:chk
                                               encoding:NSUTF8StringEncoding error:NULL] ?: @"";
            if (!chksrc.length) {
                fprintf(stderr, "xcc: error: -fbounds-check needs %s, which is missing\n",
                        chk.UTF8String);
                return 1;
            }
        }
        // Per-class allocators (`new Class` → __xtc_new_<Class>); see helper.
        NSString *combined = [NSString stringWithFormat:@"%@\n%@\n%@\n%@\n%@",
            crtsrc, rtsrc, chksrc, XTArm64ClassAllocStubs(prog), prog ?: @""];
        NSString *combinedPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-selfhost.s"];
        [combined writeToFile:combinedPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSMutableArray<NSString *> *args = [@[combinedPath, outPath] mutableCopy];
        if (opts.applePlatform)
            [args addObjectsFromArray:@[@"-platform", opts.applePlatform]];
        [args addObjectsFromArray:ownRootArgs(argv0, opts)];   // recorded absolute (#1746)
        [args addObjectsFromArray:neededLibs];               // #import <Lib> dylib paths
        [args addObjectsFromArray:userDylibs];               // resolved -l<name> dylib paths
        [args addObjectsFromArray:linkerRaw];                // forwarded ld directives (-rpath, …)
        int rc = runChild(ln, args);
        if (!opts.verbose) [fm removeItemAtPath:combinedPath error:NULL];
        if (rc == 0) {
            if (!opts.quiet)
                fprintf(stderr, "xcc: arm64 executable (self-hosted, no clang) -> '%s'\n", outPath.UTF8String);
            return finishMachO(opts, argv0, outPath);
        }
        if (!clangFallbackAllowed()) return clangFallbackRefused("arm64 in-house link");
        warnToolchainFallback(opts, "this arm64 executable",
                              "the in-house link failed and XTC_ALLOW_CLANG_FALLBACK is set");
    } else if (useSelfHost(opts) && sysLibs) {
        warnToolchainFallback(opts, "this arm64 executable",
                              "it links system libraries the in-house linker cannot yet resolve");
    }

    // clang links the program against the same runtime as the in-house link,
    // entered at crt-macos.s's _xtc_start (which calls the program's _main).
    NSString *asmText = [NSString stringWithContentsOfFile:asmPath
                                                  encoding:NSUTF8StringEncoding error:NULL];
    NSArray<NSString *> *rtFiles = arm64ClangRuntime(opts, support, asmText, NO);
    if (!rtFiles) return 1;
    NSMutableArray<NSString *> *a = [@[@"clang", @"-arch", @"arm64", @"-O2"] mutableCopy];
    [a addObjectsFromArray:rtFiles];
    [a addObjectsFromArray:@[asmPath, @"-Wl,-e,_xtc_start"]];
    // Link against every `#import <Lib>` dylib the front end recorded. Each is
    // an absolute path to a lib<name>.dylib; clang takes the path verbatim, and
    // an `@loader_path` rpath lets the produced binary find the dylib beside it
    // (or in the same lib dir) at run time without DYLD_LIBRARY_PATH.
    NSMutableSet<NSString *> *rpaths = [NSMutableSet set];
    for (NSString *lib in neededLibs) {
        [a addObject:lib];
        NSString *dir = [lib stringByDeletingLastPathComponent];
        if (dir.length) [rpaths addObject:dir];
    }
    for (NSString *dir in rpaths)
        [a addObjectsFromArray:@[@"-Wl,-rpath", [@"-Wl," stringByAppendingString:dir]]];
    // System-library / framework passthrough (#6): -l<name>, -framework <F>,
    // -Xlinker <arg>, -Wl,... forwarded to clang, plus $XTC_LDFLAGS. macOS keeps
    // libobjc / the frameworks in the dyld shared cache (no DWARF .dylib to
    // #import), so this is how an ObjC/AppKit program links against them.
    [a addObjectsFromArray:appendLinkerFlags(opts, NO)];   // -L/-l/-framework/-Xlinker/$XTC_LDFLAGS
    [a addObjectsFromArray:@[@"-o", outPath]];
    int rc = runChild(@"/usr/bin/env", a);
    if (rc == 0 && !opts.quiet)
        fprintf(stderr, "xcc: arm64 executable -> '%s'\n", outPath.UTF8String);
    if (rc == 0) return finishMachO(opts, argv0, outPath);
    return rc;
}

// Build an arm64 macOS `.dylib` from `--emit-lib` output — the native-host
// analogue of linkArm9Shared. The library's public functions were kept and
// `.globl`-exported by xtcg-arm64 --emit-lib; here we assemble them, link a
// main-less runtime stub (so `new`/ARC in the library still resolve), and
// embed the module interface as a Mach-O `__XTC,__iface` section that an app's
// `#import <Lib>` reads back to type-check against the real binary.
//
// Objects cross the boundary safely: every image's `_xtc_alloc`/`_xtc_new_*`
// bottoms out in libc `malloc`, so the heap is shared, and a destructor is
// dispatched through the absolute function pointer stamped into the object
// header at allocation time (valid across images under ASLR).
// An android build through the NDK's clang (--no-self-host, or the fallback
// after a failed in-house link): refused. That path compiled a generated C
// runtime that no longer matched the object layout the back ends emit (the
// 32-bit refcount, then the compact header); the in-house link, the default,
// uses the generated rt-android.s. To come back the way the macOS path did
// (arm64ClangRuntime), once a machine with the NDK can test it.
static int androidClangRefused(void) {
    fprintf(stderr, "xcc: error: android builds do not go through the NDK's clang at present: "
                    "use the in-house link (the default, without --no-self-host)\n");
    return 1;
}

// The runtime the in-house link uses, as clang's inputs: crt-macos.s (an
// executable's entry, _xtc_start), rt-macos.s, a checked build's reporter, the
// iOS shim, and the per-class allocators. Each is its own file: rt-macos.s
// marks .subsections_via_symbols, and the program's branches to its own local
// labels must not fall under it. One runtime for both links, so the clang path
// cannot drift from the object layout the back ends emit (it had: the C stub it
// used to generate still wrote the header from before the 32-bit refcount).
// Nil, after saying why, when a piece is missing.
static NSArray<NSString *> *_Nullable arm64ClangRuntime(XTCommandLineOptions *opts, NSString *support,
                                                        NSString *prog, BOOL forLibrary) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *files = [NSMutableArray array];
    NSMutableArray<NSString *> *want = [NSMutableArray array];
    if (!forLibrary) [want addObject:@"arm64/runtime/crt-macos.s"];
    [want addObject:@"arm64/runtime/rt-macos.s"];
    if (opts.boundsReport && opts.effectiveTarget.checkedRuntime.length)
        [want addObject:[@"arm64/runtime" stringByAppendingPathComponent:opts.effectiveTarget.checkedRuntime]];
    if (opts.applePlatform)
        [want addObject:[opts.applePlatform isEqualToString:@"ios-sim"]
                            ? @"ios/runtime/xtios-sim.s" : @"ios/runtime/xtios.s"];
    for (NSString *rel in want) {
        NSString *f = [support stringByAppendingPathComponent:rel];
        if (![fm fileExistsAtPath:f]) {
            fprintf(stderr, "xcc: error: the arm64 runtime piece %s is missing\n", f.UTF8String);
            return nil;
        }
        [files addObject:f];
    }
    // The --xc-* options (#148): the crt with the call, and the filter.
    if (!forLibrary && xcArgsWanted(opts, prog)) {
        NSString *crtText = [NSString stringWithContentsOfFile:files[0] encoding:NSUTF8StringEncoding error:NULL] ?: @"";
        NSString *cp = [xtcTempDir() stringByAppendingPathComponent:@"xtc-crt.s"];
        [crtWithXcArgs(crtText) writeToFile:cp atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        files[0] = cp;
        NSString *xa = [support stringByAppendingPathComponent:@"arm64/runtime/xcargs-macos.s"];
        if (![fm fileExistsAtPath:xa]) {
            fprintf(stderr, "xcc: error: the arm64 runtime piece %s is missing\n", xa.UTF8String);
            return nil;
        }
        [files addObject:xa];
    }
    NSString *stubs = XTArm64ClassAllocStubs(prog);
    if (stubs.length) {
        NSString *sp = [xtcTempDir() stringByAppendingPathComponent:
                        forLibrary ? @"xtc-lib-allocators.s" : @"xtc-allocators.s"];
        [stubs writeToFile:sp atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [files addObject:sp];
    }
    return files;
}

// The x86-64 counterpart of XTArm64ClassAllocStubs: `new Class` lowers to a call
// to `_xtc_new_<Class>`, which is per-program (it has to know that class's
// destructor), so it cannot live in the shipped runtime. A tail jump to
// _xtc_alloc keeps the first two arguments untouched; only the third — the
// destructor — has to be placed, and that is the one register the two ABIs
// disagree on: rdx under System V, r8 under Microsoft x64.
static NSString *x86_64ClassAllocStubs(NSString *prog, BOOL win64) {
    NSMutableString *out = [NSMutableString string];
    if (!prog) return out;
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"_xtc_new_([A-Za-z_][A-Za-z0-9_]*)" options:0 error:NULL];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSTextCheckingResult *m in [re matchesInString:prog options:0 range:NSMakeRange(0,prog.length)]) {
        NSString *cls = [prog substringWithRange:[m rangeAtIndex:1]];
        if (XTIRIsPrimitiveElemName(cls) || [seen containsObject:cls]) continue;
        [seen addObject:cls];
        [out appendFormat:@"\t.intel_syntax noprefix\n\t.text\n\t.globl\t_xtc_new_%@\n"
                          @"_xtc_new_%@:\n", cls, cls];
        // An aggregate element only, which has no dealloc: the same body in
        // every object (#663). An array of 64 KB or more is page-aligned and
        // registered as a numeric one is, so a par block can size it and
        // share it with the GPU (#113). The port's x86ClassAllocStubs.
        [out appendString:win64 ? @"\tmov\trax, rcx\n\timul\trax, rdx\n\txor\tr8d, r8d\n"
                                : @"\tmov\trax, rdi\n\timul\trax, rsi\n\txor\tedx, edx\n"];
        [out appendFormat:@"\tcmp\trax, 65536\n\tjb\t.L_xtc_new_%@_small\n\tjmp\t_xtc_alloc_aligned\n"
                          @".L_xtc_new_%@_small:\n", cls, cls];
        [out appendString:@"\tjmp\t_xtc_alloc\n"];
    }
    return out;
}

static int linkArm64Shared(const char *argv0, XTCommandLineOptions *opts,
                           NSString *asmPath, NSString *outPath,
                           NSString *_Nullable ifaceJson,
                           NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *asmText = [NSString stringWithContentsOfFile:asmPath
                                                  encoding:NSUTF8StringEncoding error:NULL];

    // ── --self-host: assemble + link + sign the dylib in-house (no clang) ──
    if (useSelfHost(opts)) {
        NSString *support = resolveSupportRoot(argv0, opts);
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-arm64");
        NSString *rt = [support stringByAppendingPathComponent:@"arm64/runtime/rt-macos.s"];
        if (support && ln && [fm fileExistsAtPath:rt]) {
            // Public API = the library's own .globl'd symbols (the runtime's
            // .globls live in rt-macos.s, which we scan separately, so they stay
            // private). Gather them from the library asm before prepending rt.
            NSMutableSet<NSString *> *exports = [NSMutableSet set];
            for (NSString *gname in globlNames(asmText))
                [exports addObject:gname];

            NSString *rtsrc = [NSString stringWithContentsOfFile:rt encoding:NSUTF8StringEncoding error:NULL];
            // libRuntime: built, it exports the runtime it carries; a library
            // that takes it links none of its own. As the port.
            if (opts.emitRuntime) {
                rtsrc = runtimeForLibRuntime(rtsrc);
                for (NSString *gname in globlNames(rtsrc))
                    [exports addObject:gname];
            } else {
                NSString *rtLibF = runtimeLibFile(argv0, opts);
                if (rtLibF) {
                    rtsrc = @"";
                    asmText = XTArm64GuardThroughGot(asmText);
                    if (![neededLibs containsObject:rtLibF]) neededLibs = [neededLibs arrayByAddingObject:rtLibF];
                }
            }
            // The iOS platform shim rides after the runtime here as it does in
            // an executable: a library's code calls `_xt_ios_log` and the fetch
            // functions through Platform.xc, and the app that loads it does not
            // export its own copy, so a dylib without the shim failed at load
            // with "symbol not found in flat namespace '__xt_ios_log'" (bug
            // 634). The shim keeps no state, so every image carrying its own
            // copy is as sound as every image carrying its own runtime.
            if (opts.applePlatform) {
                NSString *ios = [support stringByAppendingPathComponent:
                                 [opts.applePlatform isEqualToString:@"ios-sim"]
                                     ? @"ios/runtime/xtios-sim.s" : @"ios/runtime/xtios.s"];
                NSString *iossrc = [NSString stringWithContentsOfFile:ios encoding:NSUTF8StringEncoding error:NULL];
                if (!iossrc.length) {
                    fprintf(stderr, "xcc: error: the iOS runtime shim %s is missing\n", ios.UTF8String);
                    return 1;
                }
                rtsrc = [NSString stringWithFormat:@"%@\n%@", rtsrc, iossrc];
            }
            NSString *combined = [NSString stringWithFormat:@"%@\n%@\n%@",
                rtsrc, XTArm64ClassAllocStubs(asmText), asmText];
            NSString *combinedPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-selfhost-lib.s"];
            [combined writeToFile:combinedPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

            NSString *ifacePath = @"-";
            if (ifaceJson.length) {
                ifacePath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-selfhost-iface.json"];
                [ifaceJson writeToFile:ifacePath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            }
            NSString *exportsPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-selfhost-exports.txt"];
            [[[exports allObjects] componentsJoinedByString:@"\n"]
                writeToFile:exportsPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

            NSString *instName = [@"@rpath/" stringByAppendingString:outPath.lastPathComponent];
            // The user's own link inputs, resolved the same way the executable
            // path resolves them. A library that WRAPS external C — a shim
            // object plus a static archive — is self-contained only if those
            // land in the .dylib; they were being resolved by nobody here, so
            // `-Wl,shim.o -Wl,libmbedtls.a` built a library of exactly the same
            // size as passing nothing, which then aborted at load on the first
            // wrapped symbol. Only OBJECTS and ARCHIVES are bundled: a .dylib
            // on the line is a dependency, not content.
            NSMutableArray<NSString *> *libDylibs = [NSMutableArray array];
            NSMutableArray<NSString *> *libRaw = [NSMutableArray array];
            BOOL libSysLibs = NO;
            resolveUserLinkInputs(opts, fm, libDylibs, libRaw, &libSysLibs);
            NSMutableArray<NSString *> *dylibArgs =
                [@[@"--dylib", instName, ifacePath, exportsPath, combinedPath, outPath] mutableCopy];
            // The platform stamp, as the executable and object links pass it:
            // without it an `-A ios-sim` library carried LC_BUILD_VERSION
            // platform 1 (macOS) and dyld refused it, "incompatible platform
            // (have 'macOS', need 'iOS-sim')" (bug 633).
            if (opts.applePlatform)
                [dylibArgs addObjectsFromArray:@[@"-platform", opts.applePlatform]];
            [dylibArgs addObjectsFromArray:ownRootArgs(argv0, opts)];   // recorded absolute (#1746)
            // The libraries this one `#import`s (bug 440): the linker records
            // each as an LC_LOAD_DYLIB, so a client that imports only this
            // library still loads them.
            for (NSString *p in neededLibs)
                if ([p.pathExtension isEqualToString:@"dylib"]) [dylibArgs addObject:p];
            // The libraries and frameworks on the line, and the frameworks the
            // source `#import`s (Settings' native store imports CoreFoundation):
            // each is an LC_LOAD_DYLIB of the library, as it is of a program.
            // Only archives were passed, so a library that needed a framework
            // was written without it and failed to load (bug 591).
            for (NSString *p in libDylibs)
                if ([p.pathExtension isEqualToString:@"dylib"] || [p.pathExtension isEqualToString:@"tbd"])
                    [dylibArgs addObject:p];
            for (NSString *p in libDylibs)
                if ([p.pathExtension isEqualToString:@"a"]) [dylibArgs addObject:p];
            for (NSString *p in libRaw) {
                NSString *e = p.pathExtension;
                if ([e isEqualToString:@"o"] || [e isEqualToString:@"a"]) [dylibArgs addObject:p];
            }
            // Something the in-house path cannot resolve is a REFUSAL, not a
            // quiet omission — the whole failure being fixed here was content
            // that went missing without a word.
            if (libSysLibs) {
                if (!opts.quiet)
                    fprintf(stderr, "xcc: note: --emit-lib uses clang — a link input could "
                                    "not be resolved in-house\n");
            } else {
                int rc = runChild(ln, dylibArgs);
                if (!opts.verbose) {
                    [fm removeItemAtPath:combinedPath error:NULL];
                    [fm removeItemAtPath:exportsPath error:NULL];
                }
                if (rc == 0 && !opts.quiet)
                    fprintf(stderr, "xcc: arm64 shared library (self-hosted, no clang) -> '%s'\n",
                            outPath.UTF8String);
                if (rc == 0) return 0;
                if (!clangFallbackAllowed())
                    return clangFallbackRefused("arm64 in-house --emit-lib link");
            }
        }
        if (!opts.quiet)
            fprintf(stderr, "xcc: note: --self-host shared-lib tools missing, using clang\n");
    }

    // The library carries its own copy of the runtime, as the in-house link
    // gives it (rt-macos.s, no crt: a dylib has no entry point), and exports
    // only its own .globl'd symbols, so the runtime's stay private to it.
    NSString *support = resolveSupportRoot(argv0, opts);
    if (!support) {
        fprintf(stderr, "xcc: error: cannot locate support/ (set XTC_HOME) — "
                "needed for the arm64 runtime\n");
        return 1;
    }
    NSArray<NSString *> *rtFiles = arm64ClangRuntime(opts, support, asmText, YES);
    if (!rtFiles) return 1;
    NSMutableString *exportList = [NSMutableString string];
    for (NSString *gname in globlNames(asmText ?: @""))
        [exportList appendFormat:@"%@\n", gname];
    NSString *exportsListPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-lib-exports.txt"];
    [exportList writeToFile:exportsListPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    // Embed the interface JSON as a Mach-O section the importer reads back.
    // Section names are `SEGMENT,SECTION`, each ≤ 16 chars: `__XTC,__iface`.
    NSString *ifaceAsmPath = nil;
    if (ifaceJson.length) {
        NSString *jsonPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-iface-lib.json"];
        [ifaceJson writeToFile:jsonPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        ifaceAsmPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-iface-lib.s"];
        NSString *ifaceAsm = [NSString stringWithFormat:
            @"\t.section __XTC,__iface\n"
            @"\t.incbin \"%@\"\n\t.byte 0\n", jsonPath];
        [ifaceAsm writeToFile:ifaceAsmPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }

    NSMutableArray<NSString *> *a =
        [@[@"clang", @"-arch", @"arm64", @"-O2", @"-dynamiclib"] mutableCopy];
    // -install_name @rpath/<lib>: the app records this as the load path, so it
    // finds the dylib next to itself (an app links with -rpath @loader_path).
    [a addObjectsFromArray:@[@"-install_name",
        [@"@rpath/" stringByAppendingString:outPath.lastPathComponent]]];
    [a addObjectsFromArray:rtFiles];
    [a addObjectsFromArray:@[asmPath, [@"-Wl,-exported_symbols_list," stringByAppendingString:exportsListPath]]];
    if (ifaceAsmPath) [a addObject:ifaceAsmPath];
    [a addObjectsFromArray:appendLinkerFlags(opts, NO)];   // -L/-l/-framework/-Xlinker/$XTC_LDFLAGS
    [a addObjectsFromArray:@[@"-o", outPath]];
    int rc = runChild(@"/usr/bin/env", a);
    if (!opts.verbose) [fm removeItemAtPath:exportsListPath error:NULL];
    if (rc == 0 && !opts.quiet)
        fprintf(stderr, "xcc: arm64 shared library -> '%s'\n", outPath.UTF8String);
    return rc;
}

// Assemble + link an x86-64 `.s` into a static Linux ELF via the musl cross-clang.
// Two steps on purpose: `clang -c` assembles (the toolchain's .cfg auto-injects a
// bogus `-lc++` only at LINK), then `ld.lld` links directly against musl crt+libc,
// The glibc x86-64 cross toolchain ($XTC_X86_64_GUI_TOOLCHAIN, default
// /opt/clang/linux-gui). Unlike the static-musl one it produces DYNAMICALLY
// linked ELF — the only x86-64 path that can emit or consume a `.so`. Returns
// the clang driver path and fills *sysrootOut; nil (with a diagnostic) if absent.
static NSString *_Nullable x86_64GuiClang(NSString *_Nonnull *_Nullable sysrootOut) {
    const char *env = getenv("XTC_X86_64_GUI_TOOLCHAIN");
    NSString *tc = env ? @(env) : @"/opt/clang/linux-gui";
    NSString *cc = [tc stringByAppendingPathComponent:@"bin/x86_64-linux-gnu-clang"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:cc]) {
        fprintf(stderr, "xcc: error: x86-64 glibc toolchain not found at '%s' "
                "(set XTC_X86_64_GUI_TOOLCHAIN) — needed for shared libraries\n", tc.UTF8String);
        return nil;
    }
    if (sysrootOut) *sysrootOut = [tc stringByAppendingPathComponent:@"x86_64-linux-gnu"];
    return cc;
}

// Emit a dynamically linked x86-64 client with the glibc toolchain. Used when the
// program `#import <Lib>`s a `.so` — a static-musl executable cannot load a glibc
// shared object, so the whole link moves to glibc. crt/libc come from the clang
// driver; the stub defines the ARC/heap runtime; each needed .so is linked with an
// $ORIGIN rpath so it resolves beside the binary at run time.
// `-dynamic`: an x86-64 executable linked dynamically against glibc — the form
// a program needs to load GTK 4 or libGL, which a static musl image cannot.
// In-house throughout: the glibc runtime (crt-glibc.s, rtgen-glibc.s) is
// checked in, glibc's own exports come from glibc-imports.map, and each -l
// library is read for its SONAME and what it defines. No clang, no ld.
static const char *const kGlibcOwnLibs[] = {"c", "m", "pthread", "dl", "rt", NULL};
// Does the executable link against glibc? The default on -A x86_64 (and
// -dynamic asks for it), except where the program imports a library xcc built:
// a --emit-lib .so carries the musl runtime, which needs the musl executable's
// startup code, so such a program keeps the musl dynamic link unless -dynamic
// was given. A library xcc built carries a `.xtc.iface` section; a C library
// does not.
static BOOL x86GlibcLink(XTCommandLineOptions *opts, NSArray<NSString *> *neededLibs) {
    if (!opts.dynamicGlibc) return NO;
    if (opts.dynamicExplicit) return YES;
    // A library xcc built against glibc (--emit-lib without -static, from
    // 0.73) names libc.so.6 among its DT_NEEDED; a musl one never does.
    NSData *tag = [@".xtc.iface" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *libc = [NSData dataWithBytes:"libc.so.6" length:10];
    for (NSString *lib in neededLibs) {
        NSData *d = [NSData dataWithContentsOfFile:lib];
        if (d && [d rangeOfData:tag options:0 range:NSMakeRange(0, d.length)].location != NSNotFound
            && [d rangeOfData:libc options:0 range:NSMakeRange(0, d.length)].location == NSNotFound)
            return NO;
    }
    return YES;
}

// The user's link line for a glibc link (executable or library): -L dirs,
// then -l libraries (a .so, or a .a pool), objects and archives named
// directly, appended to `args`. NO after an error has been reported.
static BOOL x86GlibcLinkInputs(XTCommandLineOptions *opts, NSFileManager *fm,
                               NSMutableArray<NSString *> *args) {
    // The link line: -L dirs, then -l libraries (a .so, or a .a pool), objects
    // and archives named directly. The standard multiarch directories are
    // searched after -L, so `-lgtk-4` works on the Linux host as it stands; a
    // cross-link names a copy of the libraries with -L.
    NSArray<NSString *> *lflags = appendLinkerFlags(opts, NO);
    NSMutableArray<NSString *> *dirs = [opts.libraryPaths mutableCopy] ?: [NSMutableArray array];
    for (NSString *f in lflags)
        if ([f hasPrefix:@"-L"] && f.length > 2) [dirs addObject:[f substringFromIndex:2]];
    [dirs addObjectsFromArray:@[@"/usr/lib/x86_64-linux-gnu", @"/lib/x86_64-linux-gnu",
                                @"/usr/lib64", @"/usr/lib"]];
    for (NSUInteger fi = 0; fi < lflags.count; fi++) {
        NSString *fl = lflags[fi];
        NSMutableArray<NSString *> *pieces = [NSMutableArray array];
        if ([fl hasPrefix:@"-Wl,"]) {
            for (NSString *p in [[fl substringFromIndex:4] componentsSeparatedByString:@","])
                if (p.length) [pieces addObject:p];
        } else if ([fl isEqualToString:@"-Xlinker"] && fi + 1 < lflags.count) {
            [pieces addObject:lflags[++fi]];
        } else {
            [pieces addObject:fl];
        }
        for (NSString *t in pieces) {
            if ([t hasPrefix:@"-L"]) continue;
            if ([t hasPrefix:@"-l"] && t.length > 2) {
                NSString *base = [t substringFromIndex:2];
                BOOL own = NO;
                for (int k = 0; kGlibcOwnLibs[k]; k++)
                    if ([base isEqualToString:@(kGlibcOwnLibs[k])]) own = YES;
                if (own) continue;                 // glibc itself: the import map
                NSString *found = nil;
                for (NSString *ext in @[@".so", @".a"]) {
                    for (NSString *dir in dirs) {
                        NSString *p = [dir stringByAppendingPathComponent:
                                       [NSString stringWithFormat:@"lib%@%@", base, ext]];
                        if ([fm fileExistsAtPath:p]) { found = p; break; }
                    }
                    if (found) break;
                }
                if (!found) {
                    fprintf(stderr, "xcc: error: -l%s: no lib%s.so or lib%s.a on the -L path "
                                    "or in the system library directories (cross-linking: "
                                    "-L a copy of the libraries)\n",
                            base.UTF8String, base.UTF8String, base.UTF8String);
                    return NO;
                }
                [args addObject:found];
                continue;
            }
            if (x86LinkTokenIsFileInput(t) || [t.pathExtension isEqualToString:@"so"]) {
                if (![fm fileExistsAtPath:t]) {
                    fprintf(stderr, "xcc: error: '%s': no such file\n", t.UTF8String);
                    return NO;
                }
                [args addObject:t];
                continue;
            }
            fprintf(stderr, "xcc: error: -dynamic: linker flag '%s': this driver links "
                            "in-house and takes -l, -L, .o, .a and .so only\n", t.UTF8String);
            return NO;
        }
    }
    return YES;
}

// The runtime inputs of an x86-64 link (musl or win64) with the --xc-*
// options (#148): the crt with the call (a temporary copy) and the filter as
// the next input, as the port orders them.
static void x86XcArgsInputs(XTCommandLineOptions *opts, NSString *support, NSString *prog,
                            NSMutableArray<NSString *> *rtPaths, NSString *filter) {
    if (!xcArgsWanted(opts, prog) || rtPaths.count == 0) return;
    NSString *crt = [NSString stringWithContentsOfFile:rtPaths[0] encoding:NSUTF8StringEncoding error:NULL] ?: @"";
    NSString *cp = [xtcTempDir() stringByAppendingPathComponent:
                    [@"xtc-xa-" stringByAppendingString:[rtPaths[0] lastPathComponent]]];
    [crtWithXcArgs(crt) writeToFile:cp atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    rtPaths[0] = cp;
    [rtPaths insertObject:[support stringByAppendingPathComponent:filter] atIndex:1];
}

static int linkX86_64Glibc(const char *argv0, XTCommandLineOptions *opts, NSString *asmPath,
                           NSArray<NSString *> *objects, NSString *outPath,
                           NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *support = resolveSupportRoot(argv0, opts);
    NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-x86_64");
    if (!support || !ln) {
        fprintf(stderr, "xcc: error: -dynamic: the x86-64 linker or support tree is missing\n");
        return 1;
    }
    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:@"--glibc", @"-importmap",
        [support stringByAppendingPathComponent:@"x86_64/glibc-imports.map"], nil];
    // libRuntime (owner, 2026-11-03): the crt only, its argc/argv stores and
    // the program's canaries through the GOT, the runtime the library's. As
    // the port.
    // An object link keeps the runtime its own: an xcc -c object reads the
    // canary guard directly. As the port.
    NSString *rtLibF = objects.count ? nil : runtimeLibFile(argv0, opts);
    NSString *prog = [NSString stringWithContentsOfFile:asmPath encoding:NSUTF8StringEncoding error:NULL];
    // The --xc-* options (#148): the filter after the crt, which calls it.
    BOOL xcArgs = xcArgsWanted(opts, prog);
    for (NSString *n in @[@"crt-glibc.s", @"xcargs-glibc.s", @"rtgen-glibc.s", @"rtfiles-linux.s", @"libmgen-linux.s"]) {
        BOOL isCrt = [n isEqualToString:@"crt-glibc.s"], isXa = [n isEqualToString:@"xcargs-glibc.s"];
        if (isXa && !xcArgs) continue;
        if (rtLibF && !isCrt && !isXa) continue;
        NSString *pth = [support stringByAppendingPathComponent:
                         [@"x86_64/runtime/" stringByAppendingString:n]];
        if (![fm fileExistsAtPath:pth]) {
            fprintf(stderr, "xcc: error: -dynamic: missing runtime file '%s'\n", pth.UTF8String);
            return 1;
        }
        if (isCrt && (rtLibF || xcArgs)) {
            NSString *crt = [NSString stringWithContentsOfFile:pth encoding:NSUTF8StringEncoding error:NULL] ?: @"";
            if (xcArgs) crt = crtWithXcArgs(crt);
            if (rtLibF) crt = crtArgsThroughGot(crt);
            pth = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-glibc-crt.s"];
            [crt writeToFile:pth atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        [args addObject:pth];
    }
    if (rtLibF) {
        prog = guardThroughGotX86(prog ?: @"");
        asmPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-glibc-prog.s"];
        [prog writeToFile:asmPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        if (![neededLibs containsObject:rtLibF]) neededLibs = [neededLibs arrayByAddingObject:rtLibF];
    }
    NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-glibc-newstubs.s"];
    [x86_64ClassAllocStubs(prog, NO) writeToFile:stubPath atomically:YES
                                        encoding:NSUTF8StringEncoding error:NULL];
    [args addObject:stubPath];
    [args addObject:asmPath];
    if (objects) [args addObjectsFromArray:objects];
    NSUInteger userFrom = args.count;
    if (!x86GlibcLinkInputs(opts, fm, args)) return 1;
    // The -l and .so inputs, in DT_NEEDED order before the imported libraries.
    NSMutableArray<NSString *> *sos = [NSMutableArray array];
    for (NSUInteger k = userFrom; k < args.count; k++)
        if ([args[k] hasSuffix:@".so"] || [args[k] rangeOfString:@".so."].location != NSNotFound)
            [sos addObject:args[k]];
    // libgcc as a pool: the helpers C compiled by gcc or clang calls where the
    // ISA has no instruction (__udivti3, Mbed TLS's 128-bit divide). A member
    // joins only when something still needs it.
    { NSString *gcc = x86MuslLibgcc(support); if (gcc) [args addObject:gcc]; }
    // Libraries the program #imported (xc-built .so files): DT_NEEDED, found
    // beside the program or where they were linked from (elfRunpath, #1618).
    for (NSString *lib in neededLibs) {
        [args addObject:lib];
        if ([lib hasSuffix:@".so"]) [sos addObject:lib];
    }
    [args addObjectsFromArray:@[@"-e", @"_start", @"-o", outPath]];
    addElfRunpathArgs(args, opts.effectiveTarget, sos, outPath, compilerOwnRoots(argv0, opts));
    int rc = runChild(ln, args);
    if (!opts.verbose) [fm removeItemAtPath:stubPath error:NULL];
    if (rc != 0) return 1;
    if (!opts.quiet)
        fprintf(stderr, "xcc: x86-64 dynamic ELF (glibc) -> '%s'\n", outPath.UTF8String);
    return 0;
}

static int linkX86_64Dynamic(const char *argv0, XTCommandLineOptions *opts, NSString *asmPath,
                             NSString *outPath, NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];

    // ── --self-host: a PIE that DT_NEEDEDs the libraries, linked in-house ──
    // Same writer path as an .so, plus an entry point and PT_INTERP. DT_RUNPATH
    // $ORIGIN so the library is found beside the binary without LD_LIBRARY_PATH.
    if (selfHostByDefault(opts) && !x86SelfHostCanIgnoreLinkFlags(opts)) {
        warnToolchainFallback(opts, "this x86-64 executable",
                              "the in-house linker cannot satisfy -l/-L or raw linker flags");
    } else if (selfHostByDefault(opts)) {
        NSString *support = resolveSupportRoot(argv0, opts);
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-x86_64");
        NSMutableArray<NSString *> *rtPaths = [NSMutableArray array];
        BOOL haveRt = (support != nil && ln != nil);
        for (NSString *n in @[@"crt-linux.s", @"sys-linux.s",
                              @"rtgen-linux.s", @"rtfiles-linux.s", @"libmgen-linux.s"]) {
            NSString *pth = [support stringByAppendingPathComponent:
                             [@"x86_64/runtime/" stringByAppendingString:n]];
            if (![fm fileExistsAtPath:pth]) { haveRt = NO; break; }
            [rtPaths addObject:pth];
        }
        if (haveRt) {
            NSString *prog = [NSString stringWithContentsOfFile:asmPath
                                                       encoding:NSUTF8StringEncoding error:NULL];
            x86XcArgsInputs(opts, support, prog, rtPaths, @"x86_64/runtime/xcargs-linux.s");
            NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-dyn-newstubs.s"];
            [x86_64ClassAllocStubs(prog, NO) writeToFile:stubPath atomically:YES
                                            encoding:NSUTF8StringEncoding error:NULL];
            NSMutableArray<NSString *> *args = [rtPaths mutableCopy];
            [args addObject:stubPath];
            [args addObject:asmPath];
            // No musl pool: refused, as the port refuses it (a raw exit stub
            // used to stand in for libc's exit, which the shipped driver never
            // did).
            if (!x86MuslLibc(support)) {
                fprintf(stderr, "xcc: error: the x86-64 static link needs musl's libc.a and no copy was found.\n"
                                "  looked in $XTC_MUSL_ROOT/lib, /opt/clang/linux/x86_64-linux-musl/lib,\n"
                                "  and <support>/x86_64-sysroot\n");
                return 1;
            }
            if (!x86AddMimalloc(argv0, opts, args)) return 1;
            // The user's own objects and archives (`-Wl,shim.o`), after the
            // allocator object and before libc, the order the shipped driver
            // links them in. They used to be dropped here, so a dynamic program
            // that named one fell back to clang instead.
            {
                NSMutableArray<NSString *> *uLibs = [NSMutableArray array];
                NSMutableArray<NSString *> *uRaw  = [NSMutableArray array];
                BOOL uSys = NO;
                resolveUserLinkInputs(opts, fm, uLibs, uRaw, &uSys);
                for (NSString *p in uRaw)
                    if ([p.pathExtension isEqualToString:@"o"]) [args addObject:p];
                for (NSString *p in uLibs)
                    if ([p.pathExtension isEqualToString:@"a"]) [args addObject:p];
                for (NSString *p in uRaw)
                    if ([p.pathExtension isEqualToString:@"a"]) [args addObject:p];
            }
            // The shared deps go on the line as INPUTS (not -l names): the
            // in-house linker reads each .so's soname (→ DT_NEEDED) and its
            // libc/crt imports, which it then satisfies from libc.a below and
            // exports, so the .so binds to THIS exe's one initialised musl.
            for (NSString *lib in neededLibs) [args addObject:lib];
            // The exe is the single libc provider (musl is static — no libc.so):
            // it pulls libc.a for its own AND its shared deps' needs, plus the
            // libgcc builtins pool the wrapped C may reach for.
            { NSString *libc = x86MuslLibc(support); if (libc) [args addObject:libc]; }
            { NSString *gcc = x86MuslLibgcc(support); if (gcc) [args addObject:gcc]; }
            [args addObjectsFromArray:@[@"-pie", @"-e", @"_start",
                                        @"-o", outPath]];
            addElfRunpathArgs(args, opts.effectiveTarget, neededLibs, outPath, compilerOwnRoots(argv0, opts));
            int rc = runChild(ln, args);
            if (!opts.verbose) [fm removeItemAtPath:stubPath error:NULL];
            if (rc == 0) {
                if (!opts.quiet)
                    fprintf(stderr, "xcc: x86-64 dynamic ELF (self-hosted, no clang) -> '%s'\n",
                            outPath.UTF8String);
                return 0;
            }
            if (!clangFallbackAllowed())
                return clangFallbackRefused("x86-64 in-house dynamic link");
            warnToolchainFallback(opts, "this x86-64 dynamic executable",
                                  "the in-house link failed and XTC_ALLOW_CLANG_FALLBACK is set");
        }
    }

    NSString *sysroot = nil;
    NSString *cc = x86_64GuiClang(&sysroot);
    if (!cc) return 1;
    NSString *asmText = [NSString stringWithContentsOfFile:asmPath encoding:NSUTF8StringEncoding error:NULL];
    NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-dyn-stub.c"];
    [x86_64StubSource(asmText, resolveSupportRoot(argv0, opts)) writeToFile:stubPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    NSMutableArray<NSString *> *a = [@[cc, @"--no-default-config",
        @"--target=x86_64-linux-gnu", [@"--sysroot=" stringByAppendingString:sysroot],
        @"-O2", @"-fPIC", asmPath, stubPath] mutableCopy];
    NSMutableSet<NSString *> *rpaths = [NSMutableSet set];
    for (NSString *lib in neededLibs) {
        [a addObject:lib];
        NSString *dir = [lib stringByDeletingLastPathComponent];
        if (dir.length) [rpaths addObject:dir];
    }
    [a addObject:@"-Wl,-rpath,$ORIGIN"];               // find the .so beside the binary
    for (NSString *dir in rpaths)
        [a addObject:[@"-Wl,-rpath," stringByAppendingString:dir]];
    [a addObjectsFromArray:@[@"-o", outPath]];
    int rc = runChild(@"/usr/bin/env", a);
    if (!opts.verbose) [fm removeItemAtPath:stubPath error:NULL];
    if (rc == 0 && !opts.quiet)
        fprintf(stderr, "xcc: x86-64 dynamic ELF -> '%s'\n", outPath.UTF8String);
    return rc;
}

// Build an x86-64 glibc `.so` from `--emit-lib` output — the Linux analogue of
// linkArm64Shared/linkArm9Shared. Public functions were kept + `.globl`-exported
// by xtcg-x86_64 --emit-lib; the RIP-relative codegen is already position-
// independent, so `-shared -fPIC` needs no text relocations. The serialised
// interface rides along as a `.xtc.iface` ELF section for `#import <Lib>`.
// A glibc shared library (--emit-lib on -A x86_64 without -static): the
// glibc runtime with no process entry, every import bound as for a glibc
// executable, each -l library a DT_NEEDED, and only the library's own API
// exported, so its runtime's sqrt or random cannot interpose on another
// library in the process. A program that imports it links against glibc.
static int linkX86_64GlibcShared(const char *argv0, XTCommandLineOptions *opts, NSString *asmPath,
                                 NSString *outPath, NSString *_Nullable ifaceJson,
                                 NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *support = resolveSupportRoot(argv0, opts);
    NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-x86_64");
    if (!support || !ln) {
        fprintf(stderr, "xcc: error: --emit-lib: the x86-64 linker or support tree is missing\n");
        return 1;
    }
    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:@"--glibc", @"-shared",
        @"-importmap", [support stringByAppendingPathComponent:@"x86_64/glibc-imports.map"], nil];
    // libRuntime (owner, 2026-11-03): built, it carries and exports the
    // runtime; a library that takes it carries none. As the port.
    NSString *rtLibF = runtimeLibFile(argv0, opts);
    NSMutableSet<NSString *> *rtExports = [NSMutableSet set];
    for (NSString *n in @[@"rtgen-glibc.s", @"rtfiles-linux.s", @"libmgen-linux.s"]) {
        if (rtLibF) continue;
        NSString *pth = [support stringByAppendingPathComponent:
                         [@"x86_64/runtime/" stringByAppendingString:n]];
        if (![fm fileExistsAtPath:pth]) {
            fprintf(stderr, "xcc: error: --emit-lib: missing runtime file '%s'\n", pth.UTF8String);
            return 1;
        }
        if (opts.emitRuntime) {
            NSString *t = runtimeForLibRuntime([NSString stringWithContentsOfFile:pth encoding:NSUTF8StringEncoding error:NULL] ?: @"");
            for (NSString *gname in globlNames(t))
                [rtExports addObject:gname];
            pth = [xtcTempDir() stringByAppendingPathComponent:[@"xtc-libruntime-" stringByAppendingString:n]];
            [t writeToFile:pth atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        [args addObject:pth];
    }
    NSString *prog = [NSString stringWithContentsOfFile:asmPath encoding:NSUTF8StringEncoding error:NULL];
    if (rtLibF) {
        prog = guardThroughGotX86(prog ?: @"");
        asmPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-glibc-so-prog.s"];
        [prog writeToFile:asmPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        if (![neededLibs containsObject:rtLibF]) neededLibs = [neededLibs arrayByAddingObject:rtLibF];
    }
    // Load-time constructors run when the loader initialises the library
    // (libinit-glibc.s): it imports nothing only a program defines, so a
    // plugin loaded later runs them too (#1656). As the port.
    if ([prog containsString:@"\n__xt_ctors_start:"]) {
        NSString *li = [support stringByAppendingPathComponent:@"x86_64/runtime/libinit-glibc.s"];
        if (![fm fileExistsAtPath:li]) {
            fprintf(stderr, "xcc: error: x86-64 runtime file missing: %s\n", li.UTF8String);
            return 1;
        }
        [args addObject:li];
    }
    NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-glibc-so-newstubs.s"];
    [x86_64ClassAllocStubs(prog, NO) writeToFile:stubPath atomically:YES
                                        encoding:NSUTF8StringEncoding error:NULL];
    [args addObject:stubPath];
    [args addObject:asmPath];
    NSUInteger userFrom = args.count;
    if (!x86GlibcLinkInputs(opts, fm, args)) return 1;
    // The -l and .so inputs, in DT_NEEDED order before the imported libraries.
    NSMutableArray<NSString *> *glibcSoLibs = [NSMutableArray array];
    for (NSUInteger k = userFrom; k < args.count; k++)
        if ([args[k] hasSuffix:@".so"] || [args[k] rangeOfString:@".so."].location != NSNotFound)
            [glibcSoLibs addObject:args[k]];
    // libgcc as a pool: the helpers C compiled by gcc or clang calls where the
    // ISA has no instruction (__udivti3, Mbed TLS's 128-bit divide). A member
    // joins only when something still needs it.
    { NSString *gcc = x86MuslLibgcc(support); if (gcc) [args addObject:gcc]; }
    // The libraries this one #imports (xc-built .so files): DT_NEEDED.
    for (NSString *lib in neededLibs) {
        [args addObject:lib];
        if ([lib hasSuffix:@".so"]) [glibcSoLibs addObject:lib];
    }
    // Its own API: the globals the library's module declares.
    NSMutableSet<NSString *> *exports = [NSMutableSet set];
    for (NSString *gname in globlNames(prog))
        [exports addObject:gname];
    [exports unionSet:rtExports];
    NSString *exportsPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-glibc-so-exports.txt"];
    [[[exports.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"\n"]
        writeToFile:exportsPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSString *ifacePath = @"-";
    if (ifaceJson.length) {
        ifacePath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-glibc-so-iface.json"];
        [ifaceJson writeToFile:ifacePath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
    [args addObjectsFromArray:@[@"-soname", outPath.lastPathComponent, @"-iface", ifacePath,
                                @"-exports", exportsPath, @"-o", outPath]];
    // Found beside it, then where each library it needs was linked from,
    // libRuntime's directory among them, as a program's: the library then
    // loads into a program linked from objects, which keeps the runtime its
    // own (#620; elfRunpath, #1618).
    addElfRunpathArgs(args, opts.effectiveTarget, glibcSoLibs, outPath, compilerOwnRoots(argv0, opts));
    int rc = runChild(ln, args);
    if (!opts.verbose) {
        [fm removeItemAtPath:stubPath error:NULL];
        [fm removeItemAtPath:exportsPath error:NULL];
    }
    if (rc != 0) return 1;
    if (!opts.quiet)
        fprintf(stderr, "xcc: x86-64 shared library (glibc) -> '%s'\n", outPath.UTF8String);
    return 0;
}

static int linkX86_64Shared(const char *argv0, XTCommandLineOptions *opts, NSString *asmPath,
                            NSString *outPath, NSString *_Nullable ifaceJson,
                            NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (x86GlibcLink(opts, neededLibs))
        return linkX86_64GlibcShared(argv0, opts, asmPath, outPath, ifaceJson, neededLibs);

    // ── --self-host: write the ET_DYN in-house (no clang, no ld.lld, no glibc) ──
    // The runtime goes in whole: a library has no dead-symbol elimination here,
    // and an .so that imports its allocator from the host would defeat the point.
    // crt-linux.s is excluded — a shared object has no process entry.
    if (selfHostByDefault(opts) && !x86SelfHostCanIgnoreLinkFlags(opts)) {
        warnToolchainFallback(opts, "this x86-64 shared library",
                              "the in-house linker cannot satisfy -l/-L or raw linker flags");
    } else if (selfHostByDefault(opts)) {
        NSString *support = resolveSupportRoot(argv0, opts);
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-x86_64");
        NSMutableArray<NSString *> *rtPaths = [NSMutableArray array];
        BOOL haveRt = (support != nil && ln != nil);
        for (NSString *n in @[@"sys-linux.s", @"rtgen-linux.s", @"rtfiles-linux.s", @"libmgen-linux.s"]) {
            NSString *pth = [support stringByAppendingPathComponent:
                             [@"x86_64/runtime/" stringByAppendingString:n]];
            if (![fm fileExistsAtPath:pth]) { haveRt = NO; break; }
            [rtPaths addObject:pth];
        }
        if (!haveRt) {
            fprintf(stderr, "xcc: error: x86-64 self-host tools missing "
                    "(xtcln-x86_64=%s, runtime under %s)\n",
                    ln ? ln.UTF8String : "(missing)",
                    support ? support.UTF8String : "(no support root)");
            return 1;
        }
        NSString *prog = [NSString stringWithContentsOfFile:asmPath
                                                   encoding:NSUTF8StringEncoding error:NULL];
        NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-so-newstubs.s"];
        [x86_64ClassAllocStubs(prog, NO) writeToFile:stubPath atomically:YES
                                        encoding:NSUTF8StringEncoding error:NULL];
        // The serialised interface rides in a `.xtc.iface` section — without it a
        // consumer's `#import <Lib>` sees no classes and fails with an undefined
        // identifier far from the real cause.
        NSString *ifacePath = @"-";
        if (ifaceJson.length) {
            ifacePath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-so-iface.json"];
            [ifaceJson writeToFile:ifacePath atomically:YES
                          encoding:NSUTF8StringEncoding error:NULL];
        }
        NSMutableArray<NSString *> *args = [rtPaths mutableCopy];
        // A library with load-time constructors registers its table with the
        // program at load, and the program's _start runs it (bug 470).
        if ([prog containsString:@"\n__xt_ctors_start:"]) {
            NSString *li = [support stringByAppendingPathComponent:@"x86_64/runtime/libinit-linux.s"];
            if (![fm fileExistsAtPath:li]) {
                fprintf(stderr, "xcc: error: x86-64 runtime file missing: %s\n", li.UTF8String);
                return 1;
            }
            [args addObject:li];
        }
        [args addObject:stubPath];
        [args addObject:asmPath];
        // The user's own objects and archives, so a library that WRAPS external
        // C is self-contained — the x86-64 half of #1191/#1192. xcc-ln-x86_64
        // merges objects and pulls archive members already (#1170); the .so path
        // simply never handed them over.
        {
            NSMutableArray<NSString *> *uLibs = [NSMutableArray array];
            NSMutableArray<NSString *> *uRaw  = [NSMutableArray array];
            BOOL uSys = NO;
            resolveUserLinkInputs(opts, fm, uLibs, uRaw, &uSys);
            for (NSString *p in uLibs)
                if ([p.pathExtension isEqualToString:@"a"]) [args addObject:p];
            for (NSString *p in uRaw) {
                NSString *e = p.pathExtension;
                if ([e isEqualToString:@"o"] || [e isEqualToString:@"a"]) [args addObject:p];
            }
        }
        // We deliberately do NOT bundle musl's libc.a into the .so. A wrapped C
        // library (Mbed TLS + the socket shim) calls calloc, printf,
        // clock_gettime … but musl is a STATIC libc: bundling it would give the
        // .so its own second, uninitialised copy of musl's per-process state
        // (__libc, the TLS header, the vdso clock cache) and the first libc call
        // from the loaded .so would fault in __vdsosym. Instead libc stays an
        // IMPORT, resolved at load against the EXECUTABLE's one crt-initialised
        // musl — the consuming exe pulls the .so's libc/crt needs from libc.a and
        // exports them (see linkX86_64Dynamic + xtcln-x86_64's shared-dep
        // handling). That is how this .so RUNS a verified TLS handshake in-house.
        {   // builtins pool for the wrapped C's 128-bit division etc. (#16)
            NSString *gccA = x86MuslLibgcc(support);
            if (gccA) [args addObject:gccA];
        }
        // The libraries this one `#import`s (bug 471): each a DT_NEEDED, found
        // beside this library or where it was linked from (elfRunpath, #1618),
        // so a program that imports only this library still loads them, and
        // before this one.
        for (NSString *lib in neededLibs)
            if ([lib.pathExtension isEqualToString:@"so"]) [args addObject:lib];
        [args addObjectsFromArray:@[@"-shared", @"-soname", outPath.lastPathComponent,
                                    @"-iface", ifacePath, @"-o", outPath]];
        addElfRunpathArgs(args, opts.effectiveTarget, neededLibs, outPath, compilerOwnRoots(argv0, opts));
        int rc = runChild(ln, args);
        if (!opts.verbose) [fm removeItemAtPath:stubPath error:NULL];
        if (rc == 0) {
            if (!opts.quiet)
                fprintf(stderr, "xcc: x86-64 shared library (self-hosted, no clang) -> '%s'\n",
                        outPath.UTF8String);
            return 0;
        }
        if (!clangFallbackAllowed())
            return clangFallbackRefused("x86-64 in-house shared link");
        warnToolchainFallback(opts, "this x86-64 shared library",
                              "the in-house link failed and XTC_ALLOW_CLANG_FALLBACK is set");
    }

    NSString *sysroot = nil;
    NSString *cc = x86_64GuiClang(&sysroot);
    if (!cc) return 1;
    NSString *asmText = [NSString stringWithContentsOfFile:asmPath encoding:NSUTF8StringEncoding error:NULL];
    NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-so-stub.c"];
    [x86_64StubSource(asmText, resolveSupportRoot(argv0, opts)) writeToFile:stubPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    // Embed the interface JSON as a `.xtc.iface` section (a tiny .s with .incbin).
    NSString *ifaceAsmPath = nil;
    if (ifaceJson.length) {
        NSString *jsonPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-iface.json"];
        [ifaceJson writeToFile:jsonPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        ifaceAsmPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-iface.s"];
        NSString *ifaceAsm = [NSString stringWithFormat:
            @"\t.section .xtc.iface,\"\",%%progbits\n\t.incbin \"%@\"\n\t.byte 0\n", jsonPath];
        [ifaceAsm writeToFile:ifaceAsmPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }

    // -Bsymbolic binds the library's own defined globals locally (its refs stay
    // relative, not preemptible), matching the arm9 .so convention.
    NSMutableArray<NSString *> *a = [@[cc, @"--no-default-config",
        @"--target=x86_64-linux-gnu", [@"--sysroot=" stringByAppendingString:sysroot],
        @"-O2", @"-fPIC", @"-shared", @"-Wl,-Bsymbolic",
        [@"-Wl,-soname," stringByAppendingString:outPath.lastPathComponent],
        asmPath, stubPath] mutableCopy];
    if (ifaceAsmPath) [a addObject:ifaceAsmPath];
    [a addObjectsFromArray:@[@"-o", outPath]];
    int rc = runChild(@"/usr/bin/env", a);
    if (!opts.verbose) { [fm removeItemAtPath:stubPath error:NULL];
                         if (ifaceAsmPath) [fm removeItemAtPath:ifaceAsmPath error:NULL]; }
    if (rc == 0 && !opts.quiet)
        fprintf(stderr, "xcc: x86-64 shared library -> '%s'\n", outPath.UTF8String);
    return rc;
}

// avoiding that. Toolchain root from $XTC_X86_64_TOOLCHAIN (default /opt/clang/
// linux). Static musl → a self-contained ELF; run it on an x86-64 Linux host.
static int linkX86_64Executable(const char *argv0, XTCommandLineOptions *opts,
                                NSString *asmPath, NSString *outPath) {
    NSFileManager *fm = [NSFileManager defaultManager];

    // ── -c: compile to a relocatable ELF object and stop ──────────────────
    // The arm64 shape exactly (see linkArm64Executable): the object carries the
    // MODULE and nothing else — its own code plus its per-class allocators, and
    // deliberately no crt/runtime, which belongs to the final link and would
    // collide the moment two objects met. Unresolved references stay
    // unresolved, as relocations. Stage 1 of separate-compilation, x86_64.
    //
    // In-house regardless of `--self-host`, unlike the executable path below:
    // an object is not a link, so none of the reasons that path defers to
    // musl-clang (libc, -l flags, a loader) apply to it.
    if (opts.compileOnly) {
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-x86_64");
        if (!ln) {
            fprintf(stderr, "xcc: error: -c needs xcc-ln-x86_64 (not found)\n");
            return 1;
        }
        NSString *prog = [NSString stringWithContentsOfFile:asmPath
                                                   encoding:NSUTF8StringEncoding error:NULL];
        NSString *combined = [NSString stringWithFormat:@"%@\n%@",
                              x86_64ClassAllocStubs(prog, NO), prog ?: @""];
        NSString *objAsm = [xtcTempDir() stringByAppendingPathComponent:@"xtc-c-object-x86.s"];
        [combined writeToFile:objAsm atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        int rc = runChild(ln, @[@"--object", objAsm, outPath]);
        if (rc == 0 && !opts.quiet)
            fprintf(stderr, "xcc: x86-64 object -> '%s'\n", outPath.UTF8String);
        return rc;
    }

    // ── --self-host: assemble + link entirely in-house (no clang, no ld.lld, no
    // musl). The output talks to the kernel through raw syscalls; the runtime is
    // support/x86_64/runtime/. Unlike arm64 this is NOT host-gated — it writes
    // ELF, which is what `-A x86_64` means on any host — but it is opt-in until
    // it has as much mileage as the arm64 path.
    NSMutableArray<NSString *> *userArchives = [NSMutableArray array];
    const char *x86tcEnv = getenv("XTC_X86_64_TOOLCHAIN");
    NSString *x86tc = x86tcEnv ? @(x86tcEnv) : @"/opt/clang/linux";
    NSArray<NSString *> *x86DefDirs =
        @[[x86tc stringByAppendingPathComponent:@"x86_64-linux-musl/lib"]];
    if (selfHostByDefault(opts) && !dashLResolveArchives(opts, fm, x86DefDirs, userArchives)) {
        warnToolchainFallback(opts, "this x86-64 static executable",
                              "a -l names no static archive on the -L paths or the musl "
                              "sysroot, or a raw linker flag is not ours to honour");
    } else if (selfHostByDefault(opts)) {
        NSString *support = resolveSupportRoot(argv0, opts);
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-x86_64");
        NSArray<NSString *> *rtNames = @[@"crt-linux.s", @"sys-linux.s",
                                         @"rtgen-linux.s", @"rtfiles-linux.s", @"libmgen-linux.s"];
        NSMutableArray<NSString *> *rtPaths = [NSMutableArray array];
        BOOL haveRt = (support != nil && ln != nil);
        for (NSString *n in rtNames) {
            NSString *pth = [support stringByAppendingPathComponent:
                             [@"x86_64/runtime/" stringByAppendingString:n]];
            if (![fm fileExistsAtPath:pth]) { haveRt = NO; break; }
            [rtPaths addObject:pth];
        }
        if (!haveRt) {
            fprintf(stderr, "xcc: error: x86-64 self-host tools missing "
                    "(xtcln-x86_64=%s, runtime under %s)\n",
                    ln ? ln.UTF8String : "(missing)",
                    support ? support.UTF8String : "(no support root)");
            return 1;
        }
        // Per-class allocators, as a sixth input rather than concatenated: the
        // linker namespaces each input's local labels, and a plain concatenation
        // of separately compiled files collides on clang's .LBB numbering.
        NSString *prog = [NSString stringWithContentsOfFile:asmPath
                                                   encoding:NSUTF8StringEncoding error:NULL];
        x86XcArgsInputs(opts, support, prog, rtPaths, @"x86_64/runtime/xcargs-linux.s");
        NSString *stubs = x86_64ClassAllocStubs(prog, NO);
        NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-newstubs.s"];
        [stubs writeToFile:stubPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

        NSMutableArray<NSString *> *args = [rtPaths mutableCopy];
        [args addObject:stubPath];
        [args addObject:asmPath];
        if (!x86AddMimalloc(argv0, opts, args)) return 1;
        // The user's -l archives (finding #15), resolved above — so a program
        // may use Stdio.printf AND link -lmbedcrypto in one build. They come
        // before libc: the user's code references them, and whatever THEY need
        // from libc is still undefined when the pool is reached.
        [args addObjectsFromArray:userArchives];
        // The real libc goes LAST, so it is only ever a POOL for what is still
        // undefined: our freestanding runtime keeps its `_xt_*` contract and its
        // own definitions win, and musl supplies the rest — `dprintf`,
        // `getpid`, anything a program legitimately calls. The alternative is
        // reimplementing libc a function at a time, which is what the 6502-era
        // shims were for and is no longer the situation we are in.
        NSString *muslA = x86MuslLibc(support);
        if (!muslA) return x86MissingPool(support);
        [args addObject:muslA];
        NSString *gccA = x86MuslLibgcc(support);   // builtins pool (finding #16)
        if (gccA) [args addObject:gccA];
        [args addObjectsFromArray:@[@"-o", outPath]];
        int rc = runChild(ln, args);
        if (!opts.verbose) [fm removeItemAtPath:stubPath error:NULL];
        if (rc == 0) {
            if (!opts.quiet)
                fprintf(stderr, "xcc: x86-64 ELF (self-hosted, no clang) -> '%s'\n",
                        outPath.UTF8String);
            return 0;
        }
        if (!clangFallbackAllowed())
            return clangFallbackRefused("x86-64 in-house link");
        warnToolchainFallback(opts, "this x86-64 static executable",
                              "the in-house link failed and XTC_ALLOW_CLANG_FALLBACK is set");
    }

    const char *tcEnv = getenv("XTC_X86_64_TOOLCHAIN");
    NSString *tc = tcEnv ? @(tcEnv) : @"/opt/clang/linux";
    NSString *cc      = [tc stringByAppendingPathComponent:@"bin/x86_64-linux-musl-clang"];
    NSString *lld     = [tc stringByAppendingPathComponent:@"bin/ld.lld"];
    NSString *sysroot = [tc stringByAppendingPathComponent:@"x86_64-linux-musl"];
    NSString *lib     = [sysroot stringByAppendingPathComponent:@"lib"];
    if (![fm fileExistsAtPath:cc]) {
        fprintf(stderr, "xcc: error: x86-64 musl toolchain not found at '%s' "
                "(set XTC_X86_64_TOOLCHAIN)\n", tc.UTF8String);
        return 1;
    }
    NSString *objPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64.o"];
    NSString *stubSrcPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-stub.c"];
    NSString *stubObjPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-stub.o"];

    // 1. assemble .s → .o
    int rc = runChild(@"/usr/bin/env", @[cc, @"--no-default-config",
        @"--target=x86_64-linux-musl",
        [@"--sysroot=" stringByAppendingString:sysroot], @"-c", asmPath, @"-o", objPath]);
    if (rc != 0) return rc;

    // 1b. synthesise the program-specific ARC/heap runtime (the _xtc_new_*/alloc/
    // dealloc/weak symbols the asm references) and compile it to a .o.
    NSString *asmText = [NSString stringWithContentsOfFile:asmPath encoding:NSUTF8StringEncoding error:NULL];
    [x86_64StubSource(asmText, resolveSupportRoot(argv0, opts)) writeToFile:stubSrcPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    rc = runChild(@"/usr/bin/env", @[cc, @"--no-default-config", @"--target=x86_64-linux-musl",
        [@"--sysroot=" stringByAppendingString:sysroot], @"-O2", @"-c", stubSrcPath, @"-o", stubObjPath]);
    if (rc != 0) { if (!opts.verbose) [fm removeItemAtPath:objPath error:NULL]; return rc; }

    // 2. link static-musl with ld.lld (crt1/crti + program + stub + libc/libm + crtn)
    NSMutableArray<NSString *> *la = [@[lld, @"-static"] mutableCopy];
    for (NSString *o in @[@"crt1.o", @"crti.o"]) [la addObject:[lib stringByAppendingPathComponent:o]];
    // FIRST, ahead of the program and of libc: a static link resolves
    // left-to-right, and mimalloc only overrides what libc has not already
    // supplied.
    NSString *mi = mimallocObjectFor(@"x86_64", argv0, opts);
    if (mi) [la addObject:mi];
    [la addObject:objPath];
    [la addObject:stubObjPath];
    // User -L/-l BEFORE the system libs: with -static, ld resolves left-to-right,
    // so a user library referenced by the program must precede libc, and can in
    // turn pull symbols from libc/libm that follow it.
    [la addObjectsFromArray:appendLinkerFlags(opts, YES)];   // -L/-l (+ $XTC_LDFLAGS -L/-l)
    for (NSString *l in @[@"libc.a", @"libm.a"]) [la addObject:[lib stringByAppendingPathComponent:l]];
    [la addObject:[lib stringByAppendingPathComponent:@"crtn.o"]];
    [la addObjectsFromArray:@[@"-o", outPath]];
    rc = runChild(@"/usr/bin/env", la);

    if (!opts.verbose) { [fm removeItemAtPath:objPath error:NULL];
                         [fm removeItemAtPath:stubSrcPath error:NULL];
                         [fm removeItemAtPath:stubObjPath error:NULL]; }
    if (rc == 0 && !opts.quiet)
        fprintf(stderr, "xcc: x86-64 ELF -> '%s'\n", outPath.UTF8String);
    return rc;
}

// The per-program inputs a win64 link adds to the runtime: the class
// allocator stubs, and for a DLL an empty constructor table and an empty table
// of shared state where its module has none, so dllmain-win64.s always has both
// to walk.
static NSString *win64StubSource(NSString *prog, BOOL shared) {
    NSString *stubs = x86_64ClassAllocStubs(prog, YES);
    if (shared && ![prog containsString:@"\n__xt_ctors_start:"])
        stubs = [stubs stringByAppendingString:
                 @"\t.data\n__xt_ctors_start:\n__xt_ctors_end:\n\t.text\n"];
    if (shared && ![prog containsString:@"\n__xcc_sh_tab:"])
        stubs = [stubs stringByAppendingString:
                 @"\t.data\n\t.p2align 3\n__xcc_sh_tab:\n\t.quad\t0\n\t.text\n"];
    return stubs;
}

// Link a Win64 program (from xtcg-win64 output) into a static PE (.exe) with the
// mingw-w64 cross-clang. Toolchain root from $XTC_WIN64_TOOLCHAIN (default
// /opt/clang/win64). The mingw clang drives the whole pipeline — assembles the
// .s, compiles the per-program ARC/heap runtime stub, and links its own crt +
// static libc — so a single invocation yields a self-contained .exe. Runs under
// The `lib<x>.a` basenames the self-hosted win64 linker can satisfy: one per DLL
// named in support/win64/win32-imports.map. Derived from the map so regenerating
// it automatically widens what self-host accepts.
static NSSet<NSString *> *win64SelfHostCoveredLibs(const char *argv0,
                                                   XTCommandLineOptions *opts) {
    NSMutableSet<NSString *> *out = [NSMutableSet set];
    NSString *support = resolveSupportRoot(argv0, opts);
    if (!support) return out;
    NSString *body = [NSString stringWithContentsOfFile:
        [support stringByAppendingPathComponent:@"win64/win32-imports.map"]
                                               encoding:NSUTF8StringEncoding error:NULL];
    if (!body) return out;
    for (NSString *ln in [body componentsSeparatedByString:@"\n"]) {
        if (ln.length == 0 || [ln hasPrefix:@"#"]) continue;
        NSRange tab = [ln rangeOfString:@"\t"];
        if (tab.location == NSNotFound) continue;
        NSString *dll = [[[ln substringFromIndex:tab.location+1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
            componentsSeparatedByString:@"\t"].firstObject;
        NSString *stem = [dll stringByDeletingPathExtension].lowercaseString;
        if (stem.length) [out addObject:[NSString stringWithFormat:@"lib%@.a", stem]];
    }
    return out;
}

// Wine on macOS/Linux or natively on Windows.
//
// With --emit-lib the same in-house link writes a DLL instead (bug 255): the
// runtime without crt-win64.s, whose place dllmain-win64.s takes, every `.globl`
// exported, and the interface in an `xtciface` section. Nothing else differs,
// and a DLL has no toolchain fallback.
static int linkWin64Executable(const char *argv0, XTCommandLineOptions *opts,
                               NSString *asmPath, NSString *outPath,
                               NSArray<NSString *> *neededLibs,
                               NSString *_Nullable ifaceJson) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL shared = opts.emitLib && !opts.compileOnly;

    // ── -c: compile to a relocatable COFF object and stop ─────────────────
    // The arm64/x86_64 shape exactly: the object carries the MODULE and nothing
    // else — no crt, no runtime, and no import table, because an object
    // declares no imports. Unresolved references stay unresolved, as
    // relocations. In-house regardless of `--self-host`: an object is not a
    // link, so none of the reasons the executable path below defers to mingw
    // apply to it. Stage 1 of separate-compilation, win64.
    if (opts.compileOnly) {
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-win64");
        if (!ln) {
            fprintf(stderr, "xcc: error: -c needs xcc-ln-win64 (not found)\n");
            return 1;
        }
        NSString *prog = [NSString stringWithContentsOfFile:asmPath
                                                   encoding:NSUTF8StringEncoding error:NULL];
        NSString *combined = [NSString stringWithFormat:@"%@\n%@",
                              x86_64ClassAllocStubs(prog, YES), prog ?: @""];
        NSString *objAsm = [xtcTempDir() stringByAppendingPathComponent:@"xtc-c-object-win64.s"];
        [combined writeToFile:objAsm atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        int rc = runChild(ln, @[@"--object", objAsm, outPath]);
        if (rc == 0 && !opts.quiet)
            fprintf(stderr, "xcc: win64 object -> '%s'\n", outPath.UTF8String);
        return rc;
    }

    // ── --self-host: assemble + write the PE in-house (no mingw, no lld-link,
    // no Windows SDK). Windows has no stable syscall ABI, so unlike the Linux
    // path this still imports from kernel32.dll — but through an import table we
    // build ourselves, not a toolchain's.
    // Which system import libs can the in-house path satisfy? Exactly the DLLs
    // the generated symbol→DLL map covers — read that rather than keeping a
    // second hardcoded list, which drifts (it used to allow only kernel32/user32/
    // gdi32, so a program touching comctl32 was diverted to mingw even though the
    // in-house linker could have resolved it).
    NSSet<NSString *> *coveredLibs = win64SelfHostCoveredLibs(argv0, opts);
    BOOL onlySystemLibs = YES;
    // An xc library (`#import <Lib>` found libLib.dll) is linked against by
    // the in-house linker, which reads the DLL's export directory: no import
    // library, and no toolchain.
    NSMutableArray<NSString *> *xcDlls = [NSMutableArray array];
    for (NSString *lib in neededLibs) {
        if ([lib.pathExtension.lowercaseString isEqualToString:@"dll"]) {
            [xcDlls addObject:lib];
            continue;
        }
        if (![coveredLibs containsObject:lib.lastPathComponent.lowercaseString]) {
            onlySystemLibs = NO; break;
        }
    }
    // The user's -l archives, resolved to lib<name>.a on the -L paths or the
    // mingw sysroot (finding #15's win64 face: -l used to force the mingw
    // fallback, which links the C library but not the in-house runtime, so
    // Stdio.printf's _xt_fmt_f went undefined the moment any -l appeared).
    NSMutableArray<NSString *> *w64UserArchives = [NSMutableArray array];
    const char *w64tcEnv = getenv("XTC_WIN64_TOOLCHAIN");
    NSString *w64tc = w64tcEnv ? @(w64tcEnv) : @"/opt/clang/win64";
    NSArray<NSString *> *w64DefDirs =
        @[[w64tc stringByAppendingPathComponent:@"x86_64-w64-mingw32/lib"],
          [w64tc stringByAppendingPathComponent:@"x86_64-w64-mingw32/clang-rt"]];
    BOOL w64ArchivesOK = dashLResolveArchives(opts, fm, w64DefDirs, w64UserArchives);
    if (shared && !(onlySystemLibs && w64ArchivesOK)) {
        fprintf(stderr, "xcc: error: a win64 DLL links in-house only, and this one names "
                "a library the in-house linker cannot read (-l finds no static archive, "
                "or a system library outside the import map)\n");
        return 1;
    }
    if ((selfHostByDefault(opts) || shared) && onlySystemLibs && w64ArchivesOK) {
        NSString *support = resolveSupportRoot(argv0, opts);
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-win64");
        NSMutableArray<NSString *> *rtPaths = [NSMutableArray array];
        BOOL haveRt = (support != nil && ln != nil);
        // libRuntime.dll (#1642): an image that takes it links none of the
        // runtime and imports it, and reads the canary guard through its
        // import slot. As the port's linkWin64.
        NSString *rtLibF = runtimeLibFile(argv0, opts);
        NSArray<NSString *> *rtNames = shared
            ? (rtLibF ? @[@"dllmain-win64.s"] : @[@"rtgen-win64.s", @"rtfiles-win64.s", @"libmgen-win64.s", @"dllmain-win64.s"])
            : (rtLibF ? @[@"crt-win64.s"] : @[@"crt-win64.s", @"rtgen-win64.s", @"rtfiles-win64.s", @"libmgen-win64.s"]);
        for (NSString *n in rtNames) {
            NSString *pth = [support stringByAppendingPathComponent:
                             [@"win64/runtime/" stringByAppendingString:n]];
            if (![fm fileExistsAtPath:pth]) { haveRt = NO; break; }
            [rtPaths addObject:pth];
        }
        if (haveRt) {
            NSString *prog = [NSString stringWithContentsOfFile:asmPath
                                                       encoding:NSUTF8StringEncoding error:NULL];
            NSString *progPath = asmPath;
            if (rtLibF) {
                prog = guardThroughImpX86(prog ?: @"");
                progPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-win64-rtlib.s"];
                [prog writeToFile:progPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            }
            if (!shared) x86XcArgsInputs(opts, support, prog, rtPaths, @"win64/runtime/xcargs-win64.s");
            NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-win64-newstubs.s"];
            [win64StubSource(prog, shared) writeToFile:stubPath atomically:YES
                                              encoding:NSUTF8StringEncoding error:NULL];
            NSMutableArray<NSString *> *args = [rtPaths mutableCopy];
            [args addObject:stubPath];
            [args addObject:progPath];
            // The xc DLLs this image imports, after the assembly inputs, and
            // libRuntime.dll.
            [args addObjectsFromArray:xcDlls];
            if (rtLibF && ![xcDlls containsObject:rtLibF]) [args addObject:rtLibF];
            // The user's -l archives before the libc pool (finding #15).
            [args addObjectsFromArray:w64UserArchives];
            // The real C runtime goes LAST, so it is only ever a POOL for what
            // is still undefined: our freestanding runtime's own definitions
            // win, and mingw supplies the rest — snprintf, and anything else a
            // program legitimately calls. Same arrangement as musl on x86-64.
            for (NSString *a in win64Libc(support) ?: @[]) [args addObject:a];
            // Everything the freestanding runtime reaches the OS through. Only
            // the ones actually referenced end up in the import table.
            [args addObjectsFromArray:@[@"-import",
                @"kernel32.dll:ExitProcess,GetStdHandle,WriteFile,VirtualAlloc,"
                @"GetSystemTimeAsFileTime,Sleep"]];
            // The generated symbol→DLL table, so a program can call ANY Win32
            // entry point (GetStockObject, CreateWindowExA, InitCommonControls …)
            // and not just the handful the freestanding runtime needs. Without it
            // the self-hosted path could only link runtime-only programs — masked
            // on a Mac by the fallback to mingw, fatal on a host without one.
            NSString *impMap = [support stringByAppendingPathComponent:@"win64/win32-imports.map"];
            if ([fm fileExistsAtPath:impMap])
                [args addObjectsFromArray:@[@"-importmap", impMap]];
            NSString *ifacePath = nil;
            if (shared) {
                // The interface rides in the DLL, as it does in every other
                // target's library, so `#import <Lib>` reads it from the binary.
                ifacePath = @"-";
                if (ifaceJson.length) {
                    ifacePath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-win64-dll-iface.json"];
                    [ifaceJson writeToFile:ifacePath atomically:YES
                                  encoding:NSUTF8StringEncoding error:NULL];
                }
                [args addObjectsFromArray:@[@"-shared", @"-iface", ifacePath,
                                            @"-e", @"_xt_dll_main", @"-o", outPath]];
            } else
                [args addObjectsFromArray:@[@"-e", @"_start", @"-o", outPath]];
            int rc = runChild(ln, args);
            if (!opts.verbose) {
                [fm removeItemAtPath:stubPath error:NULL];
                if (ifacePath.length > 1) [fm removeItemAtPath:ifacePath error:NULL];
                if (progPath != asmPath) [fm removeItemAtPath:progPath error:NULL];
            }
            // Windows has no run path: the loader looks for a DLL beside the
            // program first, so libRuntime.dll is copied there (unless the same
            // bytes are there already). As the port's besideImage.
            if (rc == 0 && rtLibF) {
                NSString *to = [outPath.stringByDeletingLastPathComponent
                                   stringByAppendingPathComponent:rtLibF.lastPathComponent];
                NSData *want = [NSData dataWithContentsOfFile:rtLibF];
                if (!want) {
                    fprintf(stderr, "xcc: error: cannot read '%s'\n", rtLibF.UTF8String);
                    return 1;
                }
                if (![[NSData dataWithContentsOfFile:to] isEqualToData:want] && ![want writeToFile:to atomically:NO]) {
                    fprintf(stderr, "xcc: error: cannot write '%s' beside '%s', which needs it\n",
                            to.UTF8String, outPath.UTF8String);
                    return 1;
                }
            }
            if (rc == 0) {
                if (!opts.quiet)
                    fprintf(stderr, shared ? "xcc: win64 DLL (self-hosted, no mingw) -> '%s'\n"
                                           : "xcc: win64 PE (self-hosted, no mingw) -> '%s'\n",
                            outPath.UTF8String);
                return 0;
            }
            if (shared) return 1;
            // A FAILED in-house link is the case the other four back ends already
            // treat as fatal (arm64, and x86-64 static/dynamic/shared). win64 was
            // the one site that never joined them, and that omission is precisely
            // what let a dead linker look healthy — so it joins them now.
            if (!clangFallbackAllowed()) return clangFallbackRefused("win64 in-house link");
            warnToolchainFallback(opts, "this win64 PE",
                                  "the in-house link failed and XTC_ALLOW_CLANG_FALLBACK is set");
        } else if (shared) {
            fprintf(stderr, "xcc: error: the win64 runtime .s files or xcc-ln-win64 could "
                    "not be found (check -H / the support tree)\n");
            return 1;
        } else {
            // A missing runtime .s or an unresolvable xcc-ln-win64 dropped
            // straight through to mingw without a word — the same silence, one
            // branch further out.
            warnToolchainFallback(opts, "this win64 PE",
                                  "--self-host was asked for, but the win64 runtime .s files or "
                                  "xcc-ln-win64 could not be found (check -H / the support tree)");
        }
    } else if (selfHostByDefault(opts)) {
        warnToolchainFallback(opts, "this win64 PE",
                              "--self-host was asked for, but the in-house linker cannot yet "
                              "satisfy DLL imports beyond kernel32, or -l/-L was used");
    } else {
        // The in-house path is not even ATTEMPTED without --self-host, unlike
        // macOS/arm64 where it is the default. That asymmetry is the reason a
        // dead win64 linker could sit unnoticed: the everyday command never ran
        // it. Say so on every build until the default flips.
        warnToolchainFallback(opts, "this win64 PE",
                              "-A win64 uses the mingw toolchain unless --self-host is given");
    }

    const char *tcEnv = getenv("XTC_WIN64_TOOLCHAIN");
    NSString *tc = tcEnv ? @(tcEnv) : @"/opt/clang/win64";
    NSString *cc      = [tc stringByAppendingPathComponent:@"bin/x86_64-w64-mingw32-clang"];
    NSString *sysroot = [tc stringByAppendingPathComponent:@"x86_64-w64-mingw32"];
    if (![fm fileExistsAtPath:cc]) {
        fprintf(stderr, "xcc: error: win64 mingw toolchain not found at '%s' "
                "(set XTC_WIN64_TOOLCHAIN)\n", tc.UTF8String);
        return 1;
    }
    // The per-program ARC/heap runtime stub (_xtc_alloc/_xtc_dealloc/_xtc_new_*/
    // weak/time), same generator the Linux path uses — portable C, so the mingw
    // libc backs its malloc/free/snprintf.
    NSString *asmText = [NSString stringWithContentsOfFile:asmPath encoding:NSUTF8StringEncoding error:NULL];
    NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-win64-stub.c"];
    [x86_64StubSource(asmText, resolveSupportRoot(argv0, opts)) writeToFile:stubPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    NSMutableArray<NSString *> *a = [@[cc, @"--target=x86_64-w64-mingw32",
        [@"--sysroot=" stringByAppendingString:sysroot], @"-O2", @"-static",
        asmPath, stubPath] mutableCopy];
    // Link each `#import <Lib>` DLL the front end recorded via its import library:
    // the recorded path is `libFoo.dll`; the loader binds against `libFoo.dll.a`
    // beside it. The DLL itself must be on the client's search path at run time
    // (same directory, or PATH) — under Wine the current directory suffices.
    for (NSString *lib in neededLibs) {
        NSString *implib = [lib stringByAppendingPathExtension:@"a"];  // libFoo.dll → libFoo.dll.a
        [a addObject:[fm fileExistsAtPath:implib] ? implib : lib];
    }
    // User -L/-l/-Wl,/$XTC_LDFLAGS — the mingw clang is a compiler driver, so it
    // takes the same flag set as the macOS clang path.
    [a addObjectsFromArray:appendLinkerFlags(opts, NO)];
    [a addObjectsFromArray:@[@"-o", outPath]];
    if (getenv("XTC_WIN64_MAP"))
        [a addObject:[@"-Wl,-Map," stringByAppendingString:
              [outPath stringByAppendingPathExtension:@"map"]]];
    int rc = runChild(@"/usr/bin/env", a);
    if (!opts.verbose) [fm removeItemAtPath:stubPath error:NULL];
    if (rc == 0 && !opts.quiet)
        fprintf(stderr, "xcc: win64 PE -> '%s'\n", outPath.UTF8String);
    return rc;
}

// Read the Cortex-A9 ABI flags from support/arm9/bsp-flags.sh (which extracts
// -mcpu/-mfpu/-mfloat-abi from the Vitis BSP, with its own documented fallback).
// Captured + whitespace-split into argv tokens; falls back to the known defaults
// if the script is missing or fails.
static NSArray<NSString *> *arm9BspFlags(NSString *script) {
    NSArray<NSString *> *fallback =
        @[@"-mcpu=cortex-a9", @"-mfloat-abi=hard", @"-mfpu=vfpv3"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:script]) return fallback;
    NSTask *t = [[NSTask alloc] init];
    t.launchPath = @"/bin/sh";
    t.arguments = @[script];
    NSPipe *pipe = [NSPipe pipe];
    t.standardOutput = pipe;
    if (!canLaunchTool(t.launchPath)) return fallback;
    [t launch];
    NSData *d = [[pipe fileHandleForReading] readDataToEndOfFile];
    [t waitUntilExit];
    if (t.terminationStatus != 0) return fallback;
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *p in [s componentsSeparatedByCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]])
        if (p.length) [out addObject:p];
    return out.count ? out : fallback;
}

// (The Tier-1 static bare-metal arm9 path — linkArm9Executable + crt0 + the
// newlib-static support/arm9/runtime/libxt.c — was removed: arm9 output is always

// a loader-hosted PIC .so now (linkArm9Shared, below). Its semihosting runtime
// is gone with it.)

// Print a one-line PIC-contract pre-flight from `readelf` (a shape check before
// the loader: ET_DYN/EM_ARM, the relocation types, undefined-symbol count). Best
// effort — never fails the build.
static void arm9PicPreflight(NSString *soPath) {
    NSTask *t = [[NSTask alloc] init];
    t.launchPath = @"/usr/bin/env";
    t.arguments = @[@"sh", @"-c",
        [NSString stringWithFormat:
         @"t=$(arm-none-eabi-readelf -h '%@' 2>/dev/null | awk -F: '/Type:/{print $2}' | xargs);"
         @"r=$(arm-none-eabi-readelf -r '%@' 2>/dev/null | grep -oE 'R_ARM_[A-Z_0-9]+' | sort | uniq -c | tr '\\n' ' ');"
         @"u=$(arm-none-eabi-readelf --dyn-syms '%@' 2>/dev/null | awk 'NR>3 && $7==\"UND\" && $8!=\"\"{print $8}' | tr '\\n' ' ');"
         // An EMPTY report is not a clean one. With readelf absent every field
         // comes back blank and the line reads like a passed check — which is
         // exactly what it looked like on a host with the GNU toolchain hidden,
         // the one case where the in-house path most needs verifying.
         @"if [ -z \"$t\" ]; then"
         @"  echo \"xcc: PIC pre-flight SKIPPED (no arm-none-eabi-readelf) — NOT CHECKED\" 1>&2;"
         @"else"
         @"  echo \"xcc: PIC pre-flight: type=$t  relocs=[$r] undefined=[$u]\" 1>&2;"
         @"fi",
         soPath, soPath, soPath]];
    // readelf absent — skip the probe rather than failing the build.
    if (canLaunchTool(t.launchPath)) { [t launch]; [t waitUntilExit]; }
}

// Assemble + link an arm9 `.s` into a SELF-CONTAINED position-independent ET_DYN
// (.so) for the Tier-2 xtos loader. PIC codegen (xtcg-arm9 --pic) emits
// `ldr =sym` address loads so references become R_ARM_RELATIVE; this links them
// with the minimal semihosting runtime (libxt-pic.c, newlib-free) under
// `-fPIC -shared -nostdlib -Bsymbolic` so the image has no undefined symbols and
// no crt0 (the loader resolves `main` from .dynsym and calls it). `-lgcc`
// supplies the integer divide helpers (__aeabi_uidiv…).
// Find a shared library file (e.g. "libc.so") across the user's -L dirs and the
// arm9 sysroot lib dir. Used to link the heap runtime against the device libc.
static NSString *resolveArm9SysrootLib(XTCommandLineOptions *opts, NSString *support,
                                       NSString *libName) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *dirs = [opts.libraryPaths mutableCopy] ?: [NSMutableArray array];
    if (support) [dirs addObject:[support stringByAppendingPathComponent:@"arm9/lib"]];
    for (NSString *d in dirs) {
        NSString *p = [d stringByAppendingPathComponent:libName];
        if ([fm fileExistsAtPath:p]) return p;
    }
    return nil;
}


// The per-program allocator trampolines for arm9, as ARM ASSEMBLY rather than
// C — the same split x86_64 has, where the fixed runtime is a checked-in `.s`
// and only these vary with the program. `new u8[N]` lowers to
// `_xtc_new_u8(count)`, which over-allocates eight bytes per element (always at
// least the A32 element size) and writes the same 24-byte header `_xtc_alloc`
// does; a CLASS goes through `_xtc_alloc` itself and needs nothing here.
static NSString *arm9ClassAllocStubs(NSString *prog) {
    NSMutableString *out = [NSMutableString string];
    if (!prog) return out;
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"_xtc_new_([A-Za-z_][A-Za-z0-9_]*)" options:0 error:NULL];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSTextCheckingResult *m in [re matchesInString:prog options:0
                                                  range:NSMakeRange(0, prog.length)]) {
        NSString *t = [prog substringWithRange:[m rangeAtIndex:1]];
        if ([seen containsObject:t]) continue;
        [seen addObject:t];
        // A primitive element's `_xtc_new_<T>(count)` has one argument, so the
        // stride is supplied here: eight, the widest element the A32 target
        // has. An aggregate's `_xtc_new_<T>(count, stride)` passes its own,
        // which has to be kept: eight for every one under-allocated a struct
        // wider than that, so the next allocation overlapped its tail (#722).
        [out appendFormat:
            @"\t.text\n\t.globl\t_xtc_new_%@\n\t.type\t_xtc_new_%@, %%function\n"
            @"_xtc_new_%@:\n"
            @"%@"
            @"\tmov\tr2, #0\n"
            @"\tb\t_xtc_alloc\n", t, t, t, XTIRIsPrimitiveElemName(t) ? @"\tmov\tr1, #8\n" : @""];
    }
    return out;
}

static int linkArm9Shared(const char *argv0, XTCommandLineOptions *opts,
                          NSString *asmPath, NSString *outPath,
                          NSArray<NSString *> *neededLibs,
                          NSString *_Nullable ifaceJson) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *support = resolveSupportRoot(argv0, opts);
    if (!support) {
        fprintf(stderr, "xcc: error: cannot locate support/ (set XTC_HOME) — "
                "needed for the arm9 PIC runtime\n");
        return 1;
    }
    NSString *libxtPic = [support stringByAppendingPathComponent:@"arm9/runtime/libxt-pic.c"];
    if (![fm fileExistsAtPath:libxtPic]) {
        fprintf(stderr, "xcc: error: arm9 PIC runtime not found at '%s'\n", libxtPic.UTF8String);
        return 1;
    }

    // ── -c: assemble to a relocatable object and stop ─────────────────────
    // IN-HOUSE, like the other three, through xcc-ln-arm9 — XAArm32Assembler
    // plus XTElf32Writer. It used to shell out to `arm-none-eabi-gcc -c`, which
    // is fine on a development Mac and useless everywhere else: the Cortex-A9
    // has no gcc and neither does a Windows host, and a compiler that needs
    // someone else's toolchain to produce an object is not portable, merely
    // hosted. A win64 box can now emit arm9 objects.
    //
    // The fixed runtime is NOT in the object: it belongs to the final link,
    // which merges the prebuilt runtime `.s` with the objects. Only the
    // per-type allocation trampolines, which vary with the module, are.
    //
    // `main` still gives up its name here, not at the link: the C stub owns
    // `main` and calls `xt_main`, and the rename has to happen in the module
    // that defines it — which is this one, and is not visible later.
    if (opts.compileOnly) {
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-arm9");
        if (!ln) {
            fprintf(stderr, "xcc: error: -c needs xcc-ln-arm9 (not found)\n");
            return 1;
        }
        NSString *asmText = [NSString stringWithContentsOfFile:asmPath
                                                      encoding:NSUTF8StringEncoding error:NULL];
        if (asmText) {
            // The per-type `_xtc_new_<T>` trampolines the module calls go IN
            // the object, ahead of its code, as the shipped driver does: an
            // all-source link generates them from the program's asm, and an
            // object link has no asm left to generate them from. Every link
            // path here takes the first definition of a duplicate (the gcc
            // fallback with --allow-multiple-definition), so two objects
            // carrying `_xtc_new_u8` is the same body twice.
            asmText = renameArm9MainSymbol(asmText);
            asmText = [NSString stringWithFormat:@"%@\n%@", arm9ClassAllocStubs(asmText), asmText];
            [asmText writeToFile:asmPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        int crc = runChild(ln, @[@"--object", asmPath, outPath]);
        if (crc == 0 && !opts.quiet)
            fprintf(stderr, "xcc: arm9 object -> '%s'\n", outPath.UTF8String);
        return crc;
    }

    // The tier-2 ARC/heap runtime (_xtc_alloc/_xtc_dealloc/_xtc_new_<T>), the
    // same per-program stub the executable path compiles. Linking it into the
    // .so DEFINES those symbols (so the program's refs resolve locally under
    // -Bsymbolic) — its malloc/free stay undefined and resolve dynamically
    // against libc.so (DT_NEEDED), which is the whole point of B2: the heap
    // runtime calls the device libc instead of carrying its own allocator.
    NSString *asmText = [NSString stringWithContentsOfFile:asmPath
                                                  encoding:NSUTF8StringEncoding error:NULL];
    // The xtc entry gives up the name `main` to the C stub (see above), unless
    // this is a library, which has no entry to give up.
    if (asmText && !opts.emitLib) {
        asmText = renameArm9MainSymbol(asmText);
        [asmText writeToFile:asmPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
    NSString *stubSrc = arm9StubSource(asmText, opts.emitLib);
    NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-arm9-pic-stub.c"];
    [stubSrc writeToFile:stubPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    // --emit-lib: embed the serialised module interface as a `.xtc.iface` ELF
    // section (a separate .s with .incbin, assembled into the .so). An app that
    // `#import <Lib>`s this .so reads the section back to reconstruct the public
    // declarations without source (B1).
    NSString *ifaceAsmPath = nil;
    if (ifaceJson.length) {
        NSString *jsonPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-iface.json"];
        [ifaceJson writeToFile:jsonPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        ifaceAsmPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-iface.s"];
        NSString *ifaceAsm = [NSString stringWithFormat:
            @"\t.section .xtc.iface,\"\",%%progbits\n"
            @"\t.incbin \"%@\"\n\t.byte 0\n", jsonPath];
        [ifaceAsm writeToFile:ifaceAsmPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }

    NSArray<NSString *> *bsp =
        arm9BspFlags([support stringByAppendingPathComponent:@"arm9/bsp-flags.sh"]);
    NSMutableArray<NSString *> *a = [@[@"arm-none-eabi-gcc"] mutableCopy];
    [a addObjectsFromArray:bsp];
    [a addObject:@"-mfloat-abi=softfp"];
    // -Bsymbolic: bind defined globals locally so their refs stay R_ARM_RELATIVE
    // (not preemptible ABS32/GLOB_DAT); -nostdlib: no crt / static libc (the
    // loader calls main); -lgcc: integer-divide helpers.
    // ── --self-host: assemble + link the ET_DYN entirely in-house ─────────
    // No arm-none-eabi-gcc, no ld, no libgcc: XAArm32Assembler encodes,
    // XTElf32Writer lays the image out and writes the dynamic sections the XTOS
    // loader reads. Opt-in while it earns its mileage, exactly as the x86-64
    // and win64 in-house paths were before they did.
    if (selfHostByDefault(opts)) {
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-arm9");
        NSString *rtDir = [support stringByAppendingPathComponent:@"arm9/runtime"];
        // The program entry (rtmain-arm9.s) is a program's only: a library has
        // none, and carrying it made the library import xt_main, which the
        // loader cannot resolve. As the port.
        NSArray<NSString *> *rt = opts.emitLib ? @[@"rtgen-arm9.s", @"libxtgen-arm9.s", @"aeabi64.s"]
                                               : @[@"rtmain-arm9.s", @"rtgen-arm9.s", @"libxtgen-arm9.s", @"aeabi64.s"];
        NSMutableArray<NSString *> *args = [NSMutableArray array];
        BOOL haveRt = (ln != nil);
        for (NSString *n in rt) {
            NSString *pth = [rtDir stringByAppendingPathComponent:n];
            if (![fm fileExistsAtPath:pth]) { haveRt = NO; break; }
            [args addObject:pth];
        }
        if (!haveRt) {
            fprintf(stderr, "xcc: error: arm9 self-host tools missing "
                    "(xcc-ln-arm9=%s, runtime under %s)\n",
                    ln ? ln.UTF8String : "(missing)", rtDir.UTF8String);
            return 1;
        }
        NSString *prog = [NSString stringWithContentsOfFile:asmPath
                                                   encoding:NSUTF8StringEncoding error:NULL];
        NSString *stubP = [xtcTempDir() stringByAppendingPathComponent:@"xtc-arm9-stubs.s"];
        [arm9ClassAllocStubs(prog) writeToFile:stubP atomically:YES
                                      encoding:NSUTF8StringEncoding error:NULL];
        [args addObject:stubP];
        [args addObject:asmPath];
        // The user's own objects and archives (`-Wl,shim.o -Wl,libfoo.a`), so a
        // library that WRAPS external C is self-contained. xcc-ln-arm9 merges
        // objects and pulls archive members on demand (#1189, #1190); before
        // this the driver never handed them over, so the shim stayed undefined
        // and the .so failed at LOAD on the first wrapped call — the arm9 half
        // of #1191. Only objects and archives: a `.so` is a DT_NEEDED
        // dependency, recorded below, not content to bundle.
        {
            NSMutableArray<NSString *> *uLibs = [NSMutableArray array];
            NSMutableArray<NSString *> *uRaw  = [NSMutableArray array];
            BOOL uSys = NO;
            resolveUserLinkInputs(opts, fm, uLibs, uRaw, &uSys);
            for (NSString *p in uLibs)
                if ([p.pathExtension isEqualToString:@"a"]) [args addObject:p];
            for (NSString *p in uRaw) {
                NSString *e = p.pathExtension;
                if ([e isEqualToString:@"o"] || [e isEqualToString:@"a"]) [args addObject:p];
            }
        }
        // DT_NEEDED. The loader resolves an import by NAME across the
        // libraries it has mapped, so every library that might satisfy one has
        // to be listed — `pow` lives in libm.so, and recording only libc.so is
        // how `auto_cloak` linked cleanly and then failed to LOAD.
        //
        // gcc's path trims this with --as-needed, which inspects each library's
        // symbol table. Not done here: on this device both are always present,
        // and a DT_NEEDED for a library the program does not touch costs a
        // mapping rather than a correctness problem. The `#import <lib>`
        // dependencies are listed too, by name for the same reason.
        NSMutableArray<NSString *> *head =
            [@[@"--shared", @"-o", outPath] mutableCopy];
        // The serialised interface, so `#import <Lib>` can read this library's
        // public declarations back. The .incbin `.s` built above is for the gcc
        // path; the in-house writer takes the JSON directly and gives it a
        // `.xtc.iface` section header.
        if (ifaceJson.length) {
            NSString *ij = [xtcTempDir() stringByAppendingPathComponent:@"xtc-arm9-iface.json"];
            [ifaceJson writeToFile:ij atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            [head addObjectsFromArray:@[@"-iface", ij]];
        }
        for (NSString *lib in neededLibs)
            [head addObjectsFromArray:@[@"-needed", lib.lastPathComponent]];
        for (NSString *libName in @[@"libc.so", @"libm.so"]) {
            if (resolveArm9SysrootLib(opts, support, libName))
                [head addObjectsFromArray:@[@"-needed", libName]];
        }
        if (opts.emitLib) [head addObjectsFromArray:@[@"-soname", outPath.lastPathComponent]];
        [head addObjectsFromArray:args];
        int rc = runChild(ln, head);
        if (!opts.verbose) [fm removeItemAtPath:stubP error:NULL];
        if (rc == 0 && !opts.quiet) {
            fprintf(stderr, "xcc: arm9 PIC ELF (self-hosted, no gcc) -> '%s'\n",
                    outPath.UTF8String);
            arm9PicPreflight(outPath);
        }
        return rc;
    }

    // The 64-bit helpers are OURS (support/arm9/runtime/aeabi64.s), listed ahead
    // of -lgcc so ld takes them: the device libc.so exports the 32-bit divide
    // helpers but none of the 64-bit ones, and `-lgcc` was the last reason an
    // arm9 link needed a GNU toolchain at all.
    NSString *aeabi64 = [support stringByAppendingPathComponent:@"arm9/runtime/aeabi64.s"];
    [a addObjectsFromArray:@[@"-fPIC", @"-shared", @"-nostdlib", @"-Wl,-Bsymbolic",
                             asmPath, libxtPic, stubPath]];
    if ([fm fileExistsAtPath:aeabi64]) [a addObject:aeabi64];
    [a addObject:@"-lgcc"];
    if (ifaceAsmPath) [a addObject:ifaceAsmPath];   // the .xtc.iface section
    // Library build (--emit-lib): record a DT_SONAME so an app that links this
    // .so records `DT_NEEDED <soname>` (by name, not the build path).
    if (opts.emitLib) {
        [a addObject:[NSString stringWithFormat:@"-Wl,-soname,%@",
                      outPath.lastPathComponent]];
    }

    // The program's explicit `#import <lib>` dependencies (from the front-end
    // sidecar) are linked --no-as-needed: they were requested and their symbols
    // are referenced, so each records a DT_NEEDED from its DT_SONAME.
    NSMutableSet<NSString *> *seenBase = [NSMutableSet set];
    if (neededLibs.count > 0) {
        [a addObject:@"-Wl,--no-as-needed"];
        for (NSString *lib in neededLibs) {
            [a addObject:lib];
            [seenBase addObject:lib.lastPathComponent];
        }
    }
    // The device runtime libs the xtc runtime calls into: libc.so (snprintf for
    // %f, rand, malloc/free, memcpy/memset) and libm.so (sqrt/sin/…). Linked
    // --as-needed so a NEEDED entry is recorded only for the libs a given
    // program actually pulls a symbol from — an integer program that never
    // formats a float or allocates stays free of both. Resolved across -L dirs
    // and the arm9 sysroot lib dir.
    NSMutableArray<NSString *> *asNeeded = [NSMutableArray array];
    for (NSString *libName in @[@"libc.so", @"libm.so"]) {
        if ([seenBase containsObject:libName]) continue;       // already via #import
        NSString *p = resolveArm9SysrootLib(opts, support, libName);
        if (p) [asNeeded addObject:p];
    }
    if (asNeeded.count > 0) {
        [a addObject:@"-Wl,--as-needed"];
        [a addObjectsFromArray:asNeeded];
    }
    [a addObjectsFromArray:@[@"-o", outPath]];
    int rc = runChild(@"/usr/bin/env", a);
    if (!opts.verbose) [fm removeItemAtPath:stubPath error:NULL];
    if (rc == 0 && !opts.quiet) {
        fprintf(stderr, "xcc: arm9 PIC ELF (ET_DYN) -> '%s'\n", outPath.UTF8String);
        arm9PicPreflight(outPath);
    }
    return rc;
}

/****************************************************************************\
|* arm9, stage 2: link separately-compiled objects into the loader-hosted
|* ET_DYN. Same command as linkArm9Shared builds, with the objects in place of
|* the single `.s` — and the ARC/heap stub generated from `symText`, a rendering
|* of the objects' symbol table (see the caller) rather than of asm text,
|* because at this point the asm no longer exists.
|*
|* Kept as its own function rather than another flag on linkArm9Shared: that one
|* also renames `main`, embeds a `.xtc.iface` and records a DT_SONAME, none of
|* which applies here, and threading three `if (objects)` tests through it would
|* make both paths harder to read than either is alone.
\****************************************************************************/
static int linkArm9Objects(const char *argv0, XTCommandLineOptions *opts,
                           NSArray<NSString *> *objects, NSString *symText,
                           NSString *outPath, NSArray<NSString *> *neededLibs) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *support = resolveSupportRoot(argv0, opts);
    NSString *libxtPic = support
        ? [support stringByAppendingPathComponent:@"arm9/runtime/libxt-pic.c"] : nil;
    if (!support || ![fm fileExistsAtPath:libxtPic]) {
        fprintf(stderr, "xcc: error: arm9 PIC runtime not found (set XTC_HOME)\n");
        return 1;
    }
    // ── in-house: the same ET_DYN, with no arm-none-eabi-gcc ──────────────
    // The LAST path in the compiler that shelled out to a GNU tool. xcc-ln-arm9
    // merges the objects into the assembled runtime and hands the whole thing to
    // sharedObjectFromText: — the same writer call an all-source link makes.
    //
    // The ARC/heap helpers come from the prebuilt runtime `.s`, not from
    // arm9StubSource's generated C: there is no C compiler in this path, and the
    // runtime already carries them.
    if (selfHostByDefault(opts)) {
        NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-arm9");
        NSString *rtDir = [support stringByAppendingPathComponent:@"arm9/runtime"];
        NSMutableArray<NSString *> *args = [NSMutableArray array];
        BOOL haveRt = (ln != nil);
        NSArray<NSString *> *rtObj = opts.emitLib ? @[@"rtgen-arm9.s", @"libxtgen-arm9.s", @"aeabi64.s"]
                                                  : @[@"rtmain-arm9.s", @"rtgen-arm9.s", @"libxtgen-arm9.s", @"aeabi64.s"];
        for (NSString *n in rtObj) {
            NSString *pth = [rtDir stringByAppendingPathComponent:n];
            if (![fm fileExistsAtPath:pth]) { haveRt = NO; break; }
            [args addObject:pth];
        }
        if (haveRt) {
            NSMutableArray<NSString *> *head = [@[@"--shared", @"-o", outPath] mutableCopy];
            for (NSString *lib in neededLibs)
                [head addObjectsFromArray:@[@"-needed", lib.lastPathComponent]];
            for (NSString *libName in @[@"libc.so", @"libm.so"]) {
                if (resolveArm9SysrootLib(opts, support, libName))
                    [head addObjectsFromArray:@[@"-needed", libName]];
            }
            [head addObjectsFromArray:args];
            [head addObjectsFromArray:objects];
            int rc = runChild(ln, head);
            if (rc == 0) {
                if (!opts.quiet) {
                    fprintf(stderr, "xcc: arm9 PIC ELF (from %lu object%s, no gcc) -> '%s'\n",
                            (unsigned long)objects.count, objects.count == 1 ? "" : "s",
                            outPath.UTF8String);
                    arm9PicPreflight(outPath);
                }
                return 0;
            }
            if (!clangFallbackAllowed())
                return clangFallbackRefused("arm9 in-house object link");
            warnToolchainFallback(opts, "this arm9 image",
                                  "the in-house object link failed and "
                                  "XTC_ALLOW_CLANG_FALLBACK is set");
        }
    }

    NSString *stubPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-arm9-obj-stub.c"];
    [arm9StubSource(symText, NO) writeToFile:stubPath atomically:YES
                                    encoding:NSUTF8StringEncoding error:NULL];

    NSMutableArray<NSString *> *a = [@[@"arm-none-eabi-gcc"] mutableCopy];
    [a addObjectsFromArray:arm9BspFlags([support stringByAppendingPathComponent:
                                         @"arm9/bsp-flags.sh"])];
    [a addObject:@"-mfloat-abi=softfp"];
    [a addObjectsFromArray:@[@"-fPIC", @"-shared", @"-nostdlib", @"-Wl,-Bsymbolic"]];
    // FIRST DEFINITION WINS, as the other three object links already do — but
    // GNU ld has to be told, because unlike our own linkers its default is a
    // hard error. The reason is the same one written down for x86_64: `-c`
    // compiles each module's imports INTO it, so two objects that both
    // `#import "Stdio.xc"` each define every `Stdio$*`, and the injected
    // `_xtc_obj_conforms` is in every object by construction. A duplicate here
    // is the same body twice.
    //
    // What this DOES give up is ld's own duplicate diagnostic, so the one
    // duplicate that is never benign — `<Class>$cat`, two modules extending one
    // class (§4.2) — is checked by the caller against the same `nm` output it
    // builds the stub from, before we get here.
    [a addObject:@"-Wl,--allow-multiple-definition"];
    [a addObjectsFromArray:objects];
    [a addObjectsFromArray:@[libxtPic, stubPath, @"-lgcc"]];

    NSMutableSet<NSString *> *seenBase = [NSMutableSet set];
    if (neededLibs.count > 0) {
        [a addObject:@"-Wl,--no-as-needed"];
        for (NSString *lib in neededLibs) {
            [a addObject:lib];
            [seenBase addObject:lib.lastPathComponent];
        }
    }
    NSMutableArray<NSString *> *asNeeded = [NSMutableArray array];
    for (NSString *libName in @[@"libc.so", @"libm.so"]) {
        if ([seenBase containsObject:libName]) continue;
        NSString *p = resolveArm9SysrootLib(opts, support, libName);
        if (p) [asNeeded addObject:p];
    }
    if (asNeeded.count > 0) {
        [a addObject:@"-Wl,--as-needed"];
        [a addObjectsFromArray:asNeeded];
    }
    [a addObjectsFromArray:@[@"-o", outPath]];
    int rc = runChild(@"/usr/bin/env", a);
    if (!opts.verbose) [fm removeItemAtPath:stubPath error:NULL];
    if (rc == 0 && !opts.quiet) {
        fprintf(stderr, "xcc: arm9 PIC ELF (from %lu object%s) -> '%s'\n",
                (unsigned long)objects.count, objects.count == 1 ? "" : "s",
                outPath.UTF8String);
        arm9PicPreflight(outPath);
    }
    return rc;
}

// Dispatch the IR path through xtc-fe + xtcg-<arch> subprocesses. The
// separation keeps each binary slim — Stage 8c trims their link lines.
// Returns the exit status. Cleans up the intermediate .ir tempfile.
/****************************************************************************\
|* wasm32: assemble the codegen's WAT text into <out>.wasm and write the
|* JS loader beside it, via xcc-ln-wasm32 (in-house — no wat2wasm, per the
|* native-toolchain rule: an in-house failure is a HARD error, never a
|* silent fallback). `-o prog` produces prog.wasm + prog.js; `node prog.js`
|* runs it, and the same prog.js loads in a browser unchanged.
\****************************************************************************/
static int linkWasm32Module(const char *argv0, XTCommandLineOptions *opts,
                            NSString *watPath, NSString *outPath,
                            NSArray<NSString *> *neededLibs,
                            NSString * _Nullable ifaceJson) {
    NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-wasm32");
    if (!ln) {
        fprintf(stderr, "xcc: error: xcc-ln-wasm32 not found beside xcc\n");
        return 1;
    }
    NSMutableArray<NSString *> *args =
        [NSMutableArray arrayWithObjects:watPath, outPath, nil];
    if (opts.quiet) [args addObject:@"-q"];
    // The loader template the shipped driver reads too, so the two emit the
    // same loader from one file.
    NSString *support = resolveSupportRoot(argv0, opts);
    NSString *tmpl = [support stringByAppendingPathComponent:@"wasm32/runtime/loader.js.in"];
    if (tmpl && [[NSFileManager defaultManager] fileExistsAtPath:tmpl])
        [args addObjectsFromArray:@[@"--loader", tmpl]];
    NSString *ifaceTmp = nil;
    if (opts.emitLib) {
        // Library build (W2): the interface JSON is embedded in the .wasm as
        // a custom section (the ELF `.xtc.iface` analogue) by the ln tool.
        [args addObject:@"--emit-lib"];
        if (ifaceJson.length) {
            ifaceTmp = [xtcTempDir() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"xtc-iface-%d.json", getpid()]];
            [ifaceJson writeToFile:ifaceTmp atomically:YES
                          encoding:NSUTF8StringEncoding error:NULL];
            [args addObjectsFromArray:@[@"--iface", ifaceTmp]];
        }
    }
    // The imported library names, bare. An app bakes them into its loader,
    // which fetches lib<X>.wasm + lib<X>.json beside the app and wires them.
    // A library writes them into its .json, so the loader also loads the
    // libraries it imports and sets them up before it.
    for (NSString *lib in neededLibs) {
        NSString *fn = lib.lastPathComponent;
        if (![fn hasPrefix:@"lib"] || ![fn.pathExtension isEqualToString:@"wasm"])
            continue;
        NSString *dn = [[fn substringFromIndex:3] stringByDeletingPathExtension];
        [args addObjectsFromArray:@[@"--dep", dn]];
        // …and its class-layout id, from the interface in the module (#1572).
        NSString *abi = wasmIfaceAbi(lib);
        if (abi.length)
            [args addObjectsFromArray:@[@"--dep-abi", dn, abi]];
    }
    int rc = runChild(ln, args);
    if (ifaceTmp)
        [[NSFileManager defaultManager] removeItemAtPath:ifaceTmp error:NULL];
    if (rc == 0 && !opts.quiet) {
        if (opts.emitLib)
            fprintf(stderr, "xcc: wasm32 library -> '%s.wasm' + '%s.json'\n",
                    outPath.UTF8String, outPath.UTF8String);
        else
            fprintf(stderr, "xcc: wasm32 module -> '%s.wasm' + '%s.js' "
                            "(run: node %s.js)\n",
                    outPath.UTF8String, outPath.UTF8String, outPath.UTF8String);
    }
    return rc;
}

// Merge several IR modules into one, for a link-time recompile (stage 5 of
// private:docs/Design/separate-compilation.md). The IR text is name-based at module
// scope — symbols and functions are named, types spelled inline — so the merge
// is mostly concatenation. TWO things are INDEXED and must be renumbered, and
// getting either wrong corrupts struct offsets silently rather than loudly:
//
//   layout N: …   referenced as Agg(N)
//   constant N: … referenced as #cpool:N
//
// so each module after the first has its indices shifted past the running
// totals, in the declarations AND in every reference. Duplicate symbols and
// functions (the shared runtime helpers every module carries a copy of) keep
// the FIRST definition, which is what a linker does with them anyway.
static NSString *mergeIRTexts(NSArray<NSString *> *texts) {
    NSMutableArray<NSString *> *layouts = [NSMutableArray array];
    NSMutableArray<NSString *> *constants = [NSMutableArray array];
    NSMutableArray<NSString *> *symbols = [NSMutableArray array];
    NSMutableArray<NSString *> *functions = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *seenSym = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *seenFn = [NSMutableSet set];

    NSRegularExpression *aggRe = [NSRegularExpression
        regularExpressionWithPattern:@"Agg\\((\\d+)\\)" options:0 error:NULL];
    NSRegularExpression *cpRe = [NSRegularExpression
        regularExpressionWithPattern:@"#cpool:(\\d+)" options:0 error:NULL];
    NSString *(^shift)(NSString *, NSUInteger, NSUInteger) =
        ^NSString *(NSString *text, NSUInteger dLayout, NSUInteger dConst) {
        if (!dLayout && !dConst) return text;
        NSMutableString *out = [text mutableCopy];
        // Right-to-left so an earlier replacement cannot disturb a later range.
        if (dLayout) {
            NSArray *ms = [aggRe matchesInString:out options:0 range:NSMakeRange(0, out.length)];
            for (NSTextCheckingResult *m in ms.reverseObjectEnumerator) {
                NSUInteger n = [[out substringWithRange:[m rangeAtIndex:1]] integerValue];
                [out replaceCharactersInRange:m.range
                                   withString:[NSString stringWithFormat:@"Agg(%lu)",
                                               (unsigned long)(n + dLayout)]];
            }
        }
        if (dConst) {
            NSArray *ms = [cpRe matchesInString:out options:0 range:NSMakeRange(0, out.length)];
            for (NSTextCheckingResult *m in ms.reverseObjectEnumerator) {
                NSUInteger n = [[out substringWithRange:[m rangeAtIndex:1]] integerValue];
                [out replaceCharactersInRange:m.range
                                   withString:[NSString stringWithFormat:@"#cpool:%lu",
                                               (unsigned long)(n + dConst)]];
            }
        }
        return out;
    };

    // String literals are module-local symbols numbered from 0 in every module
    // (`str_<n>`), so two objects both have a `str_3` that mean different text.
    // Module `k` (k > 0) renames its own to `str_<k>_<n>`; the originals are
    // `str_` and digits only, so the new names cannot collide.
    NSRegularExpression *strRe = [NSRegularExpression
        regularExpressionWithPattern:@"(?<![A-Za-z0-9_$])str_(\\d+)(?![A-Za-z0-9_$])"
                             options:0 error:NULL];
    NSUInteger moduleIndex = 0;
    for (NSString *raw in texts) {
        NSUInteger dLayout = layouts.count, dConst = constants.count;
        NSString *text = shift(raw, dLayout, dConst);
        if (moduleIndex > 0)
            text = [strRe stringByReplacingMatchesInString:text options:0
                        range:NSMakeRange(0, text.length)
                        withTemplate:[NSString stringWithFormat:@"str_%lu_$1",
                                      (unsigned long)moduleIndex]];
        moduleIndex++;
        NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
        for (NSUInteger i = 0; i < lines.count; i++) {
            NSString *l = lines[i];
            NSString *t = [l stringByTrimmingCharactersInSet:
                              [NSCharacterSet whitespaceCharacterSet]];
            if ([t hasPrefix:@"module "] || [t isEqualToString:@"}"] || !t.length) continue;
            if ([t hasPrefix:@"layout "]) {
                NSRange c = [t rangeOfString:@":"];
                if (c.location == NSNotFound) continue;
                [layouts addObject:[NSString stringWithFormat:@"  layout %lu%@",
                                    (unsigned long)layouts.count,
                                    [t substringFromIndex:c.location]]];
                continue;
            }
            if ([t hasPrefix:@"constant "]) {
                NSRange c = [t rangeOfString:@":"];
                if (c.location == NSNotFound) continue;
                [constants addObject:[NSString stringWithFormat:@"  constant %lu%@",
                                      (unsigned long)constants.count,
                                      [t substringFromIndex:c.location]]];
                continue;
            }
            if ([t hasPrefix:@"symbol "]) {
                NSRange sp = [t rangeOfString:@":"];
                NSString *nm = sp.location == NSNotFound ? t
                    : [[t substringWithRange:NSMakeRange(7, sp.location - 7)]
                          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                // The `attributes:` continuation belongs to its symbol line.
                NSMutableString *blk = [NSMutableString stringWithString:l];
                while (i + 1 < lines.count) {
                    NSString *nx = [lines[i+1] stringByTrimmingCharactersInSet:
                                        [NSCharacterSet whitespaceCharacterSet]];
                    if (![nx hasPrefix:@"attributes:"]) break;
                    [blk appendFormat:@"\n%@", lines[++i]];
                }
                // The first declaration of a name is kept, except that a
                // DEFINITION replaces an `extern` one: the object that imports
                // a class may come first, and its vtable declaration is only a
                // reference to the one the defining object carries.
                NSNumber *at = seenSym[nm];
                if (!at) {
                    seenSym[nm] = @(symbols.count);
                    [symbols addObject:blk];
                } else if ([symbols[at.unsignedIntegerValue] containsString:@"extern: true"]
                           && ![blk containsString:@"extern: true"]) {
                    symbols[at.unsignedIntegerValue] = blk;
                }
                continue;
            }
            if ([t hasPrefix:@"function "]) {
                NSRange par = [t rangeOfString:@"("];
                NSString *nm = par.location == NSNotFound ? t
                    : [[t substringWithRange:NSMakeRange(9, par.location - 9)]
                          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                // Take the whole body: from here to the matching `  }`.
                NSMutableString *blk = [NSMutableString stringWithString:l];
                NSUInteger j = i + 1;
                for (; j < lines.count; j++) {
                    [blk appendFormat:@"\n%@", lines[j]];
                    if ([lines[j] isEqualToString:@"  }"]) break;
                }
                i = j;
                if (![seenFn containsObject:nm]) { [seenFn addObject:nm]; [functions addObject:blk]; }
                continue;
            }
        }
    }
    NSMutableString *out = [NSMutableString stringWithString:@"module \"lto\" {\n"];
    for (NSString *l in layouts)   [out appendFormat:@"%@\n", l];
    for (NSString *l in constants) [out appendFormat:@"%@\n", l];
    for (NSString *l in symbols)   [out appendFormat:@"%@\n", l];
    for (NSString *l in functions) [out appendFormat:@"%@\n", l];
    [out appendString:@"}\n"];
    return out;
}

static int dispatchIRPipeline(const char *argv0, XTCommandLineOptions *opts) {
    if (opts.inputFiles.count == 0) {
        fprintf(stderr, "xcc: error: no input file\n");
        return 1;
    }
    // ── linking objects: `xcc a.o b.o -o prog` ───────────────────────────
    // Multiple .xc inputs stay refused — that is a compile-many-into-one model,
    // and the whole point of separate compilation is not to need it. Multiple
    // OBJECT inputs are the opposite case: each was compiled on its own and this
    // is the link step. The runtime (crt+rt) is the primary input and the
    // objects ride as extras, which is exactly the shape the linker already
    // takes for static archives. Stage 2 of private:docs/Design/separate-compilation.md.
    {
        // A `.a` counts as a link input too: our linkers read archives, and an
        // archive on the command line is the ordinary way to say "resolve what
        // is still missing from in here". At least one `.o` is still required —
        // an archive is a POOL, so a link of nothing but pools has nothing to
        // seed the demand and would produce an empty image rather than an error.
        BOOL allObjects = YES, anyObject = NO;
        for (NSString *f in opts.inputFiles) {
            NSString *e = f.pathExtension;
            // `.obj` too: the name Windows tools give a COFF object.
            if ([e isEqualToString:@"o"] || [e isEqualToString:@"obj"]) { anyObject = YES; continue; }
            if ([e isEqualToString:@"a"]) continue;
            allObjects = NO; break;
        }
        allObjects = allObjects && anyObject;

        // The `#import <Lib>` list each object recorded when it was compiled.
        // An object link has no front end, so this sidecar is the only way it
        // can learn that the program needs a library at all — and getting it
        // wrong fails at LOAD ("Symbol not found"), never at link, because the
        // undefined symbols resolve happily against a .so that is then not
        // recorded as a dependency. Union across objects, first mention wins
        // the ordering, so a library named by two modules appears once.
        NSMutableArray<NSString *> *objNeeds = [NSMutableArray array];
        if (allObjects) {
            NSMutableSet<NSString *> *seenNeed = [NSMutableSet set];
            for (NSString *o in opts.inputFiles) {
                if (![o.pathExtension isEqualToString:@"o"] && ![o.pathExtension isEqualToString:@"obj"]) continue;
                NSString *side = [[o stringByDeletingPathExtension]
                                     stringByAppendingPathExtension:@"xtc.needs"];
                NSString *body = [NSString stringWithContentsOfFile:side
                                                          encoding:NSUTF8StringEncoding error:NULL];
                for (NSString *ln in [(body ?: @"") componentsSeparatedByString:@"\n"]) {
                    NSString *t = [ln stringByTrimmingCharactersInSet:
                                      [NSCharacterSet whitespaceCharacterSet]];
                    if (!t.length || [seenNeed containsObject:t]) continue;
                    [seenNeed addObject:t];
                    // A framework is linked as -framework, not as a library.
                    if ([t hasPrefix:@"framework:"]) {
                        [opts addImportedFramework:[t substringFromIndex:10]];
                        continue;
                    }
                    [objNeeds addObject:t];
                }
            }
        }
        // -flto: every object carries its IR, so merge it and compile the
        // result as a build from source is, through this same pipeline: the
        // code generator's options (SIMD dispatch, the class arena, ...), the
        // runtime the program takes (libRuntime where the target has it) and
        // the link are a source build's, and the objects themselves are not
        // linked beside it. As the port, whose -flto link emits the merged
        // module as any other. arm9 keeps its own branch below: it records
        // the objects' library needs for its link.
        // win64: an object link, -flto's included, records no DLL dependency
        // for the xtc libraries its objects import, and keeps the runtime the
        // objects carry, so it could not share one with them (#1642): refuse
        // rather than emit a PE that dies at load. As the port.
        if (allObjects && opts.useWin64Backend && !opts.compileOnly && objNeeds.count) {
            fprintf(stderr, "xcc: error: these objects import xtc librar%s (%s), "
                    "but a win64 object link cannot record a DLL dependency for "
                    "them yet.\n  Link from source, or compile the modules "
                    "together.\n",
                    objNeeds.count == 1 ? "y" : "ies",
                    [objNeeds componentsJoinedByString:@", "].UTF8String);
            return 1;
        }
        if (allObjects && opts.lto && !opts.compileOnly && !opts.useArm9Backend
            && (opts.useX86_64Backend || opts.useWin64Backend || opts.useArm64Backend)) {
            NSMutableArray<NSString *> *irs = [NSMutableArray array];
            for (NSString *o in opts.inputFiles) {
                NSString *side = [[o stringByDeletingPathExtension] stringByAppendingPathExtension:@"xtc.ir"];
                NSString *t = [NSString stringWithContentsOfFile:side encoding:NSUTF8StringEncoding error:NULL];
                if (!t.length) {
                    fprintf(stderr, "xcc: error: -flto needs '%s' (compile that module "
                                    "with -c so it carries its IR)\n", side.UTF8String);
                    return 1;
                }
                [irs addObject:t];
            }
            NSString *mergedPath = [xtcTempDir() stringByAppendingPathComponent:@"lto.ir"];
            if (![mergeIRTexts(irs) writeToFile:mergedPath atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
                fprintf(stderr, "xcc: error: -flto: cannot write '%s'\n", mergedPath.UTF8String);
                return 1;
            }
            [opts setValue:[NSMutableArray arrayWithObject:mergedPath] forKey:@"mutableInputFiles"];
            [opts setValue:@NO forKey:@"lto"];
            return dispatchIRPipeline(argv0, opts);
        }
        if (allObjects && opts.inputFiles.count >= 1 && !opts.compileOnly
            && opts.useArm9Backend) {
            // arm9: the objects carry no runtime stub (GNU ld has no first-wins
            // for a duplicate definition, unlike our own linkers), so the ARC and
            // heap helpers are generated ONCE, here.
            //
            // Which ones? Ask `nm` rather than guess. arm9StubSource decides what
            // to emit by scanning the module's ASM TEXT for the names it
            // references, and an object's symbol table carries exactly that
            // information more precisely — undefined names are what the program
            // still needs, defined ones (written back with the `:` the scanner
            // expects after a label) are what it already has. Guessing "emit them
            // all" would work today and rot the moment a helper became
            // module-specific again.
            // -flto: merge the IR each object carries, recompile as ONE module,
            // and hand the result to the ordinary arm9 link — after the merge
            // there is a single module again, which is the case linkArm9Shared
            // already handles.
            //
            // `--pic` is LOAD-BEARING and was the whole bug when this was first
            // attempted: the loader maps the image as a PIC ET_DYN, so codegen
            // without it emits absolute addresses and the program DATA-ABORTs.
            // The ordinary path passes it via `arm9Pic`; an LTO invocation that
            // rebuilds the codegen arguments by hand has to pass it too. It
            // linked, and was 5.2 KB smaller, and faulted — a missing flag looks
            // exactly like a miscompile from the outside.
            if (opts.lto) {
                NSMutableArray<NSString *> *irs = [NSMutableArray array];
                for (NSString *o in opts.inputFiles) {
                    NSString *side = [[o stringByDeletingPathExtension]
                                         stringByAppendingPathExtension:@"xtc.ir"];
                    NSString *t = [NSString stringWithContentsOfFile:side
                                                            encoding:NSUTF8StringEncoding error:NULL];
                    if (!t.length) {
                        fprintf(stderr, "xcc: error: -flto needs '%s' (compile that module "
                                        "with -c so it carries its IR)\n", side.UTF8String);
                        return 1;
                    }
                    [irs addObject:t];
                }
                NSString *mergedPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-lto-arm9.ir"];
                [mergeIRTexts(irs) writeToFile:mergedPath atomically:YES
                                      encoding:NSUTF8StringEncoding error:NULL];
                NSString *cg = resolveSiblingTool(argv0, @"xcc-cg-arm9");
                NSString *ltoAsm = [xtcTempDir() stringByAppendingPathComponent:@"xtc-lto-arm9.s"];
                NSMutableArray<NSString *> *cgArgs2 =
                    [@[[NSString stringWithFormat:@"-O%ld", (long)opts.optimisationLevel],
                       @"--pic", @"-o", ltoAsm, mergedPath] mutableCopy];
                if (opts.quiet) [cgArgs2 insertObject:@"-q" atIndex:0];
                int crc = runChild(cg, cgArgs2);
                if (crc != 0) return crc;
                int rc2 = linkArm9Shared(argv0, opts, ltoAsm, opts.outputPath, objNeeds, nil);
                if (rc2 == 0 && !opts.quiet)
                    fprintf(stderr, "xcc: arm9 image (LTO, %lu modules) -> '%s'\n",
                            (unsigned long)opts.inputFiles.count, opts.outputPath.UTF8String);
                return rc2;
            }
            // `nm` is only needed by the GCC fallback below, whose C stub is
            // generated from the symbol list. The in-house link reads the
            // objects itself and gets the same information more directly, so
            // requiring nm up front would reintroduce the very dependency this
            // path exists to remove — and did: with the GNU toolchain hidden,
            // the link failed here before reaching the in-house branch at all.
            NSString *nmOut = @"";
            if (!selfHostByDefault(opts)) {
                NSMutableArray<NSString *> *nmArgs = [@[@"arm-none-eabi-nm"] mutableCopy];
                [nmArgs addObjectsFromArray:opts.inputFiles];
                nmOut = runChildCapturingOutput(@"/usr/bin/env", nmArgs);
                if (!nmOut) {
                    fprintf(stderr, "xcc: error: arm9 object link needs arm-none-eabi-nm "
                                    "to read '%s'\n", opts.inputFiles.firstObject.UTF8String);
                    return 1;
                }
            }
            NSMutableString *symText = [NSMutableString string];
            NSMutableSet<NSString *> *seenCat = [NSMutableSet set];
            for (NSString *ln in [nmOut componentsSeparatedByString:@"\n"]) {
                NSString *t = [ln stringByTrimmingCharactersInSet:
                               [NSCharacterSet whitespaceCharacterSet]];
                if (!t.length) continue;
                NSArray<NSString *> *f = [t componentsSeparatedByString:@" "];
                NSString *name = f.lastObject;
                if (!name.length) continue;
                BOOL undef = [f.firstObject isEqualToString:@"U"];
                // Category-chain duplicates (§4.3b) — the in-house linkers catch
                // these themselves; here ld runs with
                // --allow-multiple-definition, so the check has to be ours.
                // `C$cat$Names` (owner anchor) duplicated = the same-NAMED
                // category on one class in two modules; bare `X$cat` duplicated
                // = the class itself compiled into two modules. Either way the
                // link would silently keep one table and run one module's
                // category method as the other's body.
                NSRange catr = [name rangeOfString:@"$cat$"];
                if (!undef && catr.location != NSNotFound) {
                    if ([seenCat containsObject:name]) {
                        fprintf(stderr, "xcc: error: two modules define category "
                                "'%s' on class '%s' ('%s' defined twice). The "
                                "category name is the extender's identity "
                                "(separate-compilation §4.3b) — rename one, or "
                                "compile both from one module\n",
                                [name substringFromIndex:catr.location + 5].UTF8String,
                                [name substringToIndex:catr.location].UTF8String,
                                name.UTF8String);
                        return 1;
                    }
                    [seenCat addObject:name];
                } else if (!undef && [name hasSuffix:@"$cat"]) {
                    if ([seenCat containsObject:name]) {
                        fprintf(stderr, "xcc: error: class '%s' is compiled into two "
                                "modules ('%s', its category-chain table, defined "
                                "twice)\n",
                                [name substringToIndex:name.length - 4].UTF8String,
                                name.UTF8String);
                        return 1;
                    }
                    [seenCat addObject:name];
                }
                // `U <name>` is undefined; anything else is a definition, and the
                // scanner looks for `<Class>$dealloc:` with the label colon.
                [symText appendFormat:@"%@%@\n", name, undef ? @"" : @":"];
            }
            // The `#import <lib>` list comes from each object's `.xtc.needs`
            // sidecar, written when the module was compiled — an object link
            // has no front end to ask.
            return linkArm9Objects(argv0, opts, opts.inputFiles, symText,
                                   opts.outputPath, objNeeds);
        }
        if (allObjects && opts.inputFiles.count >= 1 && !opts.compileOnly
            && opts.useWin64Backend) {
            // win64: same shape again, with the Windows runtime as the primary
            // input and the import table built from the same map the self-host
            // executable path uses — an OBJECT declares no imports, so every
            // kernel32 call arrives here still undefined and is resolved now.
            NSString *support = resolveSupportRoot(argv0, opts);
            NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-win64");
            NSFileManager *lfm = [NSFileManager defaultManager];
            NSMutableArray<NSString *> *args = [NSMutableArray array];
            for (NSString *n in @[@"crt-win64.s", @"rtgen-win64.s", @"rtfiles-win64.s", @"libmgen-win64.s"]) {
                NSString *p = [support stringByAppendingPathComponent:
                               [@"win64/runtime/" stringByAppendingString:n]];
                if (!ln || ![lfm fileExistsAtPath:p]) {
                    fprintf(stderr, "xcc: error: win64 link tools missing "
                            "(xcc-ln-win64=%s, runtime under %s)\n",
                            ln ? ln.UTF8String : "(missing)",
                            support ? support.UTF8String : "(no support root)");
                    return 1;
                }
                [args addObject:p];
            }
            [args addObjectsFromArray:opts.inputFiles];
            // The C-runtime pool last, as the source link and the LTO object
            // link above have it: without it the objects' C calls resolved to
            // other thunks, and the PE differed from the one the source link
            // and the other driver write.
            for (NSString *a in win64Libc(support) ?: @[]) [args addObject:a];
            [args addObjectsFromArray:@[@"-import",
                @"kernel32.dll:ExitProcess,GetStdHandle,WriteFile,VirtualAlloc,"
                @"GetSystemTimeAsFileTime,Sleep"]];
            NSString *impMap = [support stringByAppendingPathComponent:@"win64/win32-imports.map"];
            if ([lfm fileExistsAtPath:impMap])
                [args addObjectsFromArray:@[@"-importmap", impMap]];
            [args addObjectsFromArray:@[@"-e", @"_start", @"-o", opts.outputPath]];
            int rc = runChild(ln, args);
            if (rc == 0 && !opts.quiet)
                fprintf(stderr, "xcc: win64 PE (from %lu object%s) -> '%s'\n",
                        (unsigned long)opts.inputFiles.count,
                        opts.inputFiles.count == 1 ? "" : "s", opts.outputPath.UTF8String);
            return rc;
        }
        if (allObjects && opts.inputFiles.count >= 1 && !opts.compileOnly
            && opts.useX86_64Backend) {
            // x86-64: the same shape, with the Linux runtime as the primary
            // input. In-house whether or not `--self-host` was asked for —
            // objects come from our own writer, so the link that consumes them
            // is ours too, and musl-clang could not read our `.s` runtime
            // anyway.
            NSString *support = resolveSupportRoot(argv0, opts);
            NSString *ln = resolveSiblingTool(argv0, @"xcc-ln-x86_64");
            NSFileManager *lfm = [NSFileManager defaultManager];
            NSMutableArray<NSString *> *args = [NSMutableArray array];
            for (NSString *n in @[@"crt-linux.s", @"sys-linux.s",
                                  @"rtgen-linux.s", @"rtfiles-linux.s", @"libmgen-linux.s"]) {
                NSString *p = [support stringByAppendingPathComponent:
                               [@"x86_64/runtime/" stringByAppendingString:n]];
                if (!ln || ![lfm fileExistsAtPath:p]) {
                    fprintf(stderr, "xcc: error: x86-64 link tools missing "
                            "(xcc-ln-x86_64=%s, runtime under %s)\n",
                            ln ? ln.UTF8String : "(missing)",
                            support ? support.UTF8String : "(no support root)");
                    return 1;
                }
                [args addObject:p];
            }
            // A `#import <Lib>` recorded by one of these objects cannot be
            // honoured by -static: a STATIC ELF has no DT_NEEDED to record it
            // in. Say so, rather than letting the link fail lower down with
            // "undefined symbol ... is the runtime missing?" — the symbols
            // really are absent, but the reason is the library. The dynamic
            // glibc link records them (#620).
            if (objNeeds.count && opts.staticLink) {
                fprintf(stderr, "xcc: error: these objects import xtc librar%s (%s), "
                        "but an x86-64 object link cannot record a shared-library "
                        "dependency yet.\n  Link from source, or compile "
                        "the modules together.\n",
                        objNeeds.count == 1 ? "y" : "ies",
                        [objNeeds componentsJoinedByString:@", "].UTF8String);
                return 1;
            }
            // The objects were compiled for glibc (the default), and are linked
            // as a build from source is: glibc, dynamic. -static gives the
            // static musl link below. As the port.
            if (!opts.staticLink) {
                NSString *none = [xtcTempDir() stringByAppendingPathComponent:@"xtc-x86_64-objlink.s"];
                [@"" writeToFile:none atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                return linkX86_64Glibc(argv0, opts, none, opts.inputFiles, opts.outputPath, objNeeds);
            }
            [args addObjectsFromArray:opts.inputFiles];
            // The libc pool, exactly as the ordinary static-exec link appends
            // it: the runtime's heap delegates to calloc/free now, and an
            // object is free to call anything musl defines.
            { NSString *mA = x86MuslLibc(support);
              if (!mA) return x86MissingPool(support);
              [args addObject:mA];
              NSString *gA = x86MuslLibgcc(support); if (gA) [args addObject:gA]; }
            [args addObjectsFromArray:@[@"-o", opts.outputPath]];
            int rc = runChild(ln, args);
            if (rc == 0 && !opts.quiet)
                fprintf(stderr, "xcc: x86-64 ELF (from %lu object%s) -> '%s'\n",
                        (unsigned long)opts.inputFiles.count,
                        opts.inputFiles.count == 1 ? "" : "s", opts.outputPath.UTF8String);
            return rc;
        }
        if (allObjects && opts.inputFiles.count >= 1 && !opts.compileOnly) {
            if (!opts.useArm64Backend) {
                fprintf(stderr, "xcc: error: linking objects is implemented for the "
                                "hosted targets only (private:docs/Design/separate-compilation.md "
                                "§7)\n");
                return 1;
            }
            NSString *support = resolveSupportRoot(argv0, opts);
            NSString *ln  = resolveSiblingTool(argv0, @"xcc-ln-arm64");
            NSString *crt = [support stringByAppendingPathComponent:@"arm64/runtime/crt-macos.s"];
            NSString *rt  = [support stringByAppendingPathComponent:@"arm64/runtime/rt-macos.s"];
            NSFileManager *lfm = [NSFileManager defaultManager];
            if (!ln || ![lfm fileExistsAtPath:crt] || ![lfm fileExistsAtPath:rt]) {
                fprintf(stderr, "xcc: error: link tools missing (ln=%s, crt=%s)\n",
                        ln ? ln.UTF8String : "(missing)", crt.UTF8String);
                return 1;
            }
            NSString *combined = [NSString stringWithFormat:@"%@\n%@",
                [NSString stringWithContentsOfFile:crt encoding:NSUTF8StringEncoding error:NULL] ?: @"",
                [NSString stringWithContentsOfFile:rt  encoding:NSUTF8StringEncoding error:NULL] ?: @""];
            if (opts.applePlatform) {                    // the iOS shim, as the source path links it
                NSString *ios = [support stringByAppendingPathComponent:
                                 [opts.applePlatform isEqualToString:@"ios-sim"]
                                     ? @"ios/runtime/xtios-sim.s" : @"ios/runtime/xtios.s"];
                NSString *iossrc = [NSString stringWithContentsOfFile:ios encoding:NSUTF8StringEncoding error:NULL];
                if (!iossrc.length) {
                    fprintf(stderr, "xcc: error: the iOS runtime shim %s is missing\n", ios.UTF8String);
                    return 1;
                }
                combined = [NSString stringWithFormat:@"%@\n%@", combined, iossrc];
            }
            NSString *rtPath = [xtcTempDir() stringByAppendingPathComponent:@"xtc-link-rt.s"];
            [combined writeToFile:rtPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            NSMutableArray<NSString *> *args =
                [@[rtPath, opts.outputPath] mutableCopy];
            // The platform stamp, as the source path passes it (137's other half).
            if (opts.applePlatform) [args addObjectsFromArray:@[@"-platform", opts.applePlatform]];
            [args addObjectsFromArray:ownRootArgs(argv0, opts)];   // recorded absolute (#1746)
            [args addObjectsFromArray:opts.inputFiles];
            [args addObjectsFromArray:objNeeds];    // LC_LOAD_DYLIB per #import <Lib>
            // -l / -framework, and libobjc when an object references ObjC, as
            // the source path resolves them (the port's arm64LinkDeps).
            NSMutableArray<NSString *> *userDylibs = [NSMutableArray array];
            NSMutableArray<NSString *> *linkerRaw = [NSMutableArray array];
            BOOL sysLibs = NO;
            resolveUserLinkInputs(opts, lfm, userDylibs, linkerRaw, &sysLibs);
            [args addObjectsFromArray:userDylibs];
            [args addObjectsFromArray:linkerRaw];
            int rc = runChild(ln, args);
            if (rc == 0 && !opts.quiet)
                fprintf(stderr, "xcc: arm64 executable (from %lu object%s) -> '%s'\n",
                        (unsigned long)opts.inputFiles.count,
                        opts.inputFiles.count == 1 ? "" : "s", opts.outputPath.UTF8String);
            return rc;
        }
    }
    // `-o foo.o` WITHOUT `-c` is the lie this whole programme exists to end
    // (design §9). What it actually did was run a full link and write an
    // EXECUTABLE to the `.o` path — reporting success on arm64, and failing
    // deep inside someone else's crt1.o on x86_64. Neither is what the person
    // who typed `.o` asked for.
    //
    // C says nothing here (`cc -o foo.o x.c` really does make an executable),
    // but in this tree `.o` means object everywhere else — `xcc a.o b.o` links
    // them — so silently meaning the opposite in one place is a trap rather
    // than a convention. Name the flag that does what they meant.
    if (!opts.compileOnly && opts.outputPath.length
        && [opts.outputPath.pathExtension isEqualToString:@"o"]) {
        fprintf(stderr, "xcc: error: '-o %s' without -c would LINK an executable and "
                        "name it '.o'. Use `-c` to compile to an object, or choose "
                        "another output name\n", opts.outputPath.UTF8String);
        return 1;
    }
    // -c is a hosted-target feature. Refuse HERE, before the per-arch dispatch:
    // the implementation lives in each backend's link function, so a target
    // without one would sail straight past it and write an EXECUTABLE to the .o
    // path. 6502 and m68k are deferred (private:docs/Design/separate-compilation.md §7).
    // android is the arm64 back end with no object writer of its own: refused,
    // as the port refuses it (its link function wrote an EXECUTABLE to the .o).
    if (opts.compileOnly && ((!opts.useArm64Backend && !opts.useX86_64Backend
        && !opts.useWin64Backend && !opts.useArm9Backend) || [opts.effectiveTarget.exeFormat isEqualToString:@"elf-pie"])) {
        fprintf(stderr, "xcc: error: -c is implemented for the hosted targets (arm64, "
                        "x86_64, win64, arm9) only — 6502 and m68k are single-module by "
                        "construction (private:docs/Design/separate-compilation.md §7)\n");
        return 1;
    }
    if (opts.inputFiles.count > 1) {
        // A source beside objects is said as xcc says it: what to do instead.
        BOOL anyObj = NO;
        for (NSString *f in opts.inputFiles) {
            NSString *e = f.pathExtension;
            if ([e isEqualToString:@"o"] || [e isEqualToString:@"obj"] || [e isEqualToString:@"a"]) anyObj = YES;
        }
        if (anyObj)
            fprintf(stderr, "xcc: error: a source file and object files cannot be mixed on one line — "
                            "compile the source with -c first, then link the objects\n");
        else
            fprintf(stderr, "xcc: error: multi-file inputs not supported on the new-IR path yet\n");
        return 1;
    }
    NSString *input = opts.inputFiles.firstObject;

    NSString *feTool = resolveSiblingTool(argv0, @"xcc-fe");
    // The target table's code generator for the row (step 2).
    NSString *cgName = [@"xcc-cg-" stringByAppendingString:opts.effectiveTarget.codegen];
    NSString *cgTool = resolveSiblingTool(argv0, cgName);
    if (!feTool || !cgTool) {
        fprintf(stderr, "xcc: error: helper binaries not found "
                        "(xtc-fe=%s, %s=%s)\n",
                feTool ? feTool.UTF8String : "(missing)",
                cgName.UTF8String,
                cgTool ? cgTool.UTF8String : "(missing)");
        return 1;
    }

    NSString *base = [input.lastPathComponent stringByDeletingPathExtension];
    // In this run's scratch directory, with its sidecars (.needs, .iface,
    // .origins): they all go when the run ends, however it ends. Beside it in
    // $TMPDIR, the sidecars were never removed and the early returns kept the
    // .ir too (some 465,000 files on one machine).
    NSString *irPath = [xtcTempDir()
        stringByAppendingPathComponent:
            [NSString stringWithFormat:@"xtc-%@-%d.ir", base, getpid()]];

    // Build the xtc-fe arg list. We need -m, -I*, -D*, -q, -V, the input,
    // and -o irPath. We can rebuild from the parsed options rather than
    // forwarding argv literally — cleaner, and lets us drop flags the fe
    // doesn't care about (e.g. -O passes through to cg).
    NSMutableArray<NSString *> *feArgs = [NSMutableArray array];
    if (opts.useArm9Backend) {
        // ARMv7-A / AArch32 (Zynq Cortex-A9): libs from support/arm9/, ARCH_armv7.
        [feArgs addObjectsFromArray:@[@"-m", @"arm9"]];
    } else if (opts.useArm64Backend) {
        [feArgs addObjectsFromArray:@[@"-m", @"arm64"]];
        // The iOS platform LAYER (support/ios/lib, OS_ios) is the front
        // end's business too: without this the front end saw plain arm64 and
        // the prelude the port found was invisible to the reference.
        if (opts.applePlatform) [feArgs addObjectsFromArray:@[@"-A", opts.applePlatform]];
    } else if (opts.useM68kBackend) {
        // Atari ST/TT platform: libs from support/atarist/, ARCH_m68k, no
        // 6502 memory model. (Was a temporary `-m arm64` shim through M2.5.)
        [feArgs addObjectsFromArray:@[@"-m", @"atarist"]];
    } else if (opts.useWin64Backend) {
        // x86-64 Windows: libs from support/win64+x86_64, ARCH_x86_64+OS_windows.
        [feArgs addObjectsFromArray:@[@"-m", @"win64"]];
    } else if (opts.targetName) {
        [feArgs addObjectsFromArray:@[@"-m", opts.targetName]];
    }
    // The target-table row, so the front end decides by the same row the
    // driver does (step 2 of the target table).
    [feArgs addObjectsFromArray:@[@"--target-row", opts.effectiveTarget.name]];
    for (NSString *path in opts.includePaths) {
        [feArgs addObjectsFromArray:@[@"-I", path]];
    }
    // Library-metadata search dirs — the front end resolves `#import <lib>`
    // against these (.so → .dynsym ∩ DWARF) and types the imported symbols.
    for (NSString *path in opts.libraryPaths) {
        [feArgs addObjectsFromArray:@[@"-L", path]];
    }
    [opts.defines enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *s) {
        [feArgs addObject:[NSString stringWithFormat:@"-D%@=%@", k, v]];
    }];
    // --par-devices=cpu with the runtime compiled into the program
    // (--no-runtime-lib, XCC_NO_RUNTIME_LIB=1 or -static): that runtime is
    // built without the GPU and remote back ends, so the program carries none
    // of their code (#1995). As the port.
    {
    const char *nrl = getenv("XCC_NO_RUNTIME_LIB");
    if (opts.parCpuOnly && (opts.noRuntimeLib || opts.staticLink || (nrl && !strcmp(nrl, "1"))))
        [feArgs addObject:@"-DPAR_CPU_ONLY=1"];
    }
    // Warning suppressions. Every -Wno- category is diagnosed by the FRONT END
    // (lexer / preprocessor / sema), so a flag the dispatcher keeps to itself
    // silences nothing: `xcc -Wno-comment` still printed the warning while
    // `xcc-fe -Wno-comment` did not. That made every documented category a
    // no-op through the driver, which is the only way most people invoke it.
    for (NSString *cat in opts.suppressedWarnings) {
        [feArgs addObject:[NSString stringWithFormat:@"-Wno-%@", cat]];
    }
    if (opts.quiet)   [feArgs addObject:@"-q"];
    // A CHECKED build is decided in the LOWERING, which runs in the front-end
    // process — so a dispatcher that keeps this to itself emits no checks at
    // all, exactly as the -Wno- note above describes. Found that way: the flag
    // parsed, the driver passed it to its own in-process lowering, and
    // `xcc -fbounds-check` still produced zero check sites.
    // The mode, resolved here, said explicitly: the front end does not
    // resolve a default of its own.
    [feArgs addObject:!opts.boundsCheck ? @"-fno-bounds-check"
                      : opts.boundsReport ? @"-fbounds-check" : @"-fbounds-check=light"];
    if (opts.checkFreed)
        [feArgs addObject:@"-fcheck-freed"]; // #2000
    // -g: the LOWERING stamps source locations on instructions (front end), and
    // the back end turns them into line tables, so both processes are told.
    if (opts.debugInfo) [feArgs addObject:@"-g"];
    if (opts.emitLib) [feArgs addObject:@"--emit-lib"];  // L2: write the .xtc.iface sidecar
    for (NSString* d in opts.privateDirs ?: @[])         // a library's private files (#1728)
        [feArgs addObjectsFromArray:@[ @"--private", d ]];
    // The class-layout id (#1572) comes from the library's FINAL name; the
    // front end writes to a temporary file. As XTCompilerDriver's libraryAbiId.
    if (opts.emitLib && opts.outputPath.length)
        {
        NSString* b = opts.outputPath.lastPathComponent;
        if ([b hasPrefix:@"lib"]) b = [b substringFromIndex:3];
        NSRange dot = [b rangeOfString:@"."];
        if (dot.location != NSNotFound) b = [b substringToIndex:dot.location];
        NSMutableString* abiId = [NSMutableString string];
        for (const char* u = b.UTF8String; *u; u++)
            {
            char c = *u;
            BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
            [abiId appendFormat:@"%c", ok ? c : '_'];
            }
        // An empty id (a library named `lib.dylib`) is passed as one, so the
        // front end does not fall back to its temporary file's name.
        [feArgs addObjectsFromArray:@[@"--class-abi-id", abiId.length ? abiId : @"-"]];
        }
    // An executable or a library of xc alone, built and linked here (#15): one
    // xc source, no -c, not the runtime, nothing named for the link (-l,
    // -framework, -Xlinker, -Wl, $XTC_LDFLAGS). As the port's programIsPureXc;
    // the front end adds the libraries the program imports.
    {
    NSString* in = opts.inputFiles.count == 1 ? opts.inputFiles.firstObject : nil;
    const char* envLd = getenv("XTC_LDFLAGS");
    BOOL pure = in && ([in hasSuffix:@".xc"] || [in hasSuffix:@".xt"]) && !opts.compileOnly
                && !opts.emitRuntime && opts.linkerArgs.count == 0 && !(envLd && envLd[0]);
    if (pure) [feArgs addObject:@"--pure-program"];
    }
    // libRuntime: building it, its member list; a program, the target's library.
    if (opts.emitRuntime) {
        NSString *sr = resolveSupportRoot(argv0, opts);
        if (sr) [feArgs addObjectsFromArray:@[@"--runtime-members", [sr stringByAppendingPathComponent:@"generic/lib/Runtime.list"]]];
        // …and the files it also carries for plugin hosts and their plugins
        // (#1853); the front end takes them on the targets that share state.
        if (sr) [feArgs addObjectsFromArray:@[@"--runtime-shared", [sr stringByAppendingPathComponent:@"generic/lib/RuntimeShared.list"]]];
    } else if (runtimeLibFile(argv0, opts)) {
        [feArgs addObjectsFromArray:@[@"--runtime-lib", runtimeLibFile(argv0, opts)]];
        // The program knows it shares the library, and which (a plugin built
        // to share it loads only into a program that does). As the port.
        [feArgs addObject:[NSString stringWithFormat:@"-DXC_RUNTIME_LIB=\"%s\"", XTC_VERSION]];
    }
    NSString *pendingRt = opts.emitRuntime ? nil : pendingRuntimeLibFile(argv0, opts);
    if (pendingRt) [feArgs addObjectsFromArray:@[@"--pending-runtime-lib", pendingRt]];
    if (opts.emitIface) [feArgs addObject:@"--emit-iface"];  // same sidecar, without becoming a library build
    // -c wants the same sidecar (stage 3): the front end is a separate process,
    // so it has to be told, or compileOnly is simply false over there.
    if (opts.compileOnly) [feArgs addObject:@"-c"];
    // A program linked with an xcc object is numbered as that object (#654).
    else if (!opts.emitLib && linkJoinsXcObjects(opts)) [feArgs addObject:@"--link-joins-objects"];
    if (opts.verbose) [feArgs addObject:@"-V"];
    if (opts.xtcHome) [feArgs addObjectsFromArray:@[@"-H", opts.xtcHome]];
    // Nothing to forward for ARC: the flag is retired (bug 026) and ARC is
    // always on. `delete` of a struct or primitive array — the case those
    // programs actually needed — is now allowed outright, so there is no
    // front-end mode to keep the two paths in step on. (-falloc is left for
    // xtc-fe to resolve from the target.)
    //
    // -f[no-]thread-safe-arc IS forwarded, and the reason is easy to miss:
    // atomic ARC is a BACK-END decision (hence the cgArgs forward further down),
    // but the race-free static-init once that rides the same switch is decided
    // in LOWERING — which runs here, in xcc-fe. Without this the flag reaches the
    // back end and silently misses the front end, so -fno-thread-safe-arc still
    // emitted the once, and the fixture meant to prove the fix passed with the
    // fix turned off.
    // arm9 linked by gcc: its generated runtime has no class-array arena (#636).
    if (opts.noSelfHost)               [feArgs addObject:@"-fno-class-arena"];
    if (opts.threadSafeARC == 1)      [feArgs addObject:@"-fthread-safe-arc"];
    else if (opts.threadSafeARC == 0) [feArgs addObject:@"-fno-thread-safe-arc"];
    if (opts.parKernelsAll)           [feArgs addObject:@"-fpar-kernels=all"];
    if (opts.parCpuOnly)              [feArgs addObject:@"--par-devices=cpu"];
    if (opts.noParFuse)               [feArgs addObject:@"-fno-par-fuse"];
    if (opts.noParChain)              [feArgs addObject:@"-fno-par-chain"];
    // A by-protocol plugin image (#1860): the parse writes the boundary
    // entry points, which runs in the front-end process.
    if (opts.pluginAbi)               [feArgs addObject:@"-fplugin-abi"];
    // The style, spelled out: the front end's own default is auto.
    if (!opts.parAuto)                [feArgs addObject:@"--par-style=cpu"];
    else if (opts.parDeviceDefault == 1) [feArgs addObject:@"--par-style=threads"];
    else if (opts.parDeviceDefault == 2) [feArgs addObject:@"--par-style=gpu"];
    if (opts.goalDefault == 1)        [feArgs addObject:@"-fgoal=speed"];
    if (opts.goalDefault == 2)        [feArgs addObject:@"-fgoal=accuracy"];
    // The optimisation level: without it the front end reads its own default
    // (-O3), whatever the command line says.
    [feArgs addObject:[NSString stringWithFormat:@"-O%ld", (long)opts.optimisationLevel]];
    if (opts.warnParAuto)             [feArgs addObject:@"-Wpar-auto"];
    if (opts.warnParFields)           [feArgs addObject:@"-Wpar-fields"];   // #146: the front end reports
    if (opts.migrateVersions.length)
        [feArgs addObject:[NSString stringWithFormat:@"--migrate=%@",
                           opts.migrateVersions]];
    [feArgs addObjectsFromArray:@[input, @"-o", irPath]];

    // IR text as the input (what --emit-ir writes, and an -flto link's merged
    // module): it is already what the front end would produce, so it is the
    // IR, and the front end does not run. As the port.
    int feRc;
    if ([input.pathExtension isEqualToString:@"ir"]) {
        NSString *t = [NSString stringWithContentsOfFile:input encoding:NSUTF8StringEncoding error:NULL];
        if (!t || ![t writeToFile:irPath atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
            fprintf(stderr, "xcc: error: cannot read '%s'\n", input.UTF8String);
            return 1;
        }
        feRc = 0;
    } else
        feRc = runChild(feTool, feArgs);
    if (feRc != 0) {
        [[NSFileManager defaultManager] removeItemAtPath:irPath error:NULL];
        return feRc < 0 ? 1 : feRc;
    }
    // --emit-ir: the module as lowering left it, before any optimisation, to
    // stderr. As the port.
    if (opts.emitIR) {
        NSString *t = [NSString stringWithContentsOfFile:irPath encoding:NSUTF8StringEncoding error:NULL];
        if (t) fputs(t.UTF8String, stderr);
    }

    // Pick up the DT_NEEDED sidecar the front end wrote (the .so paths whose
    // symbols this program imports). The dispatcher can't see #import itself,
    // so the front end hands them across via `<irPath>.needs`.
    NSString *needsPath = [irPath stringByAppendingPathExtension:@"needs"];
    NSArray<NSString *> *neededLibs = @[];
    // Every line in the front end's order, frameworks included, for an
    // object's .xtc.needs: a -c object whose loop became a par block calls the
    // par runtime's CoreFoundation and Metal, and an object link learns that
    // only from the sidecar.
    NSMutableArray<NSString *> *needsLines = [NSMutableArray array];
    {
        NSString *needsBody = [NSString stringWithContentsOfFile:needsPath
                                                        encoding:NSUTF8StringEncoding error:NULL];
        if (needsBody.length) {
            NSMutableArray<NSString *> *libs = [NSMutableArray array];
            for (NSString *ln in [needsBody componentsSeparatedByString:@"\n"]) {
                NSString *t = [ln stringByTrimmingCharactersInSet:
                                  [NSCharacterSet whitespaceCharacterSet]];
                if (t.length) [needsLines addObject:t];
                // An `#import`ed system framework is linked as -framework.
                if ([t hasPrefix:@"framework:"]) {
                    [opts addImportedFramework:[t substringFromIndex:10]];
                    continue;
                }
                if (t.length) [libs addObject:t];
            }
            neededLibs = libs;
        }
        [[NSFileManager defaultManager] removeItemAtPath:needsPath error:NULL];
    }
    // The front end took the pending libRuntime: the program imports an xc
    // library, so from here it shares the runtime.
    if (pendingRt && [neededLibs containsObject:pendingRt]) gWin64RuntimeTaken = YES;

    // --emit-lib: the front end serialised the public declarations to
    // `<irPath>.iface`; the dispatcher embeds them in the library's `.xtc.iface`
    // section so an app can `#import <Lib>` the binary (B1).
    NSString *ifaceSidecar = [irPath stringByAppendingPathExtension:@"iface"];
    NSString *ifaceJson = (opts.emitLib || opts.compileOnly || opts.emitIface)
        ? [NSString stringWithContentsOfFile:ifaceSidecar encoding:NSUTF8StringEncoding error:NULL]
        : nil;
    // --emit-iface: the interface IS the output. Stop here — the caller is a
    // designer asking what this source declares, not a build asking for code,
    // and running codegen would be pure latency in an editor loop.
    if (opts.emitIface) {
        if (!ifaceJson.length) {
            fprintf(stderr, "xcc: --emit-iface: no public declarations to describe\n");
            return 1;
        }
        if (opts.outputPath.length && ![opts.outputPath isEqualToString:@"-"]) {
            NSError *werr = nil;
            if (![ifaceJson writeToFile:opts.outputPath atomically:YES
                               encoding:NSUTF8StringEncoding error:&werr]) {
                fprintf(stderr, "xcc: cannot write '%s': %s\n",
                        opts.outputPath.UTF8String,
                        werr.localizedDescription.UTF8String ?: "write failed");
                return 1;
            }
            if (!opts.quiet)
                fprintf(stderr, "xcc: interface -> '%s'\n", opts.outputPath.UTF8String);
        } else {
            fputs(ifaceJson.UTF8String, stdout);
            if (![ifaceJson hasSuffix:@"\n"]) fputc('\n', stdout);
        }
        return 0;
    }
    if (!oneRuntimeWithLibraries(argv0, opts, neededLibs)) return 1;
    // -c keeps it beside the object as `<out>.xtc.iface`: the interface is a
    // BUILD ARTIFACT of compiling the module, exactly as the .o is, and whoever
    // compiles against this module reads it rather than its source.
    // A sidecar with nothing to say is removed, so one left by an earlier
    // build of the same object cannot be read as this one's (-flto would build
    // the old program from a stale .xtc.ir). Every write is checked.
    if (opts.compileOnly) {
        NSString *side = [[opts.outputPath stringByDeletingPathExtension]
                             stringByAppendingPathExtension:@"xtc.iface"];
        if (!writeSidecar(side, ifaceJson)) return 1;
        // Where each definition came from (#663): the link refuses a name two
        // objects define from different origins. The front end wrote it beside
        // its IR.
        NSString *origins = [NSString stringWithContentsOfFile:[irPath stringByAppendingPathExtension:@"origins"]
                                                      encoding:NSUTF8StringEncoding error:NULL];
        if (!writeSidecar([[opts.outputPath stringByDeletingPathExtension]
                              stringByAppendingPathExtension:@"xtc.origins"], origins)) return 1;
        if (ifaceJson.length && !opts.quiet)
            fprintf(stderr, "xcc: interface -> '%s'\n", side.UTF8String);
    }
    // ...and the same for the DT_NEEDED list. `#import <Lib>` is a FRONT-END
    // fact, discovered when the module was compiled, and an object link has no
    // front end — so without this the linker cannot know the program needs the
    // library at all. It does not fail at link (the symbols come from the
    // object's own undefined list and resolve against the .so on the command
    // line, or not at all); it fails at LOAD, with "Symbol not found".
    //
    // Written even when EMPTY, so the link can tell "this object needs nothing"
    // apart from "this object predates the sidecar and I know nothing about it".
    if (opts.compileOnly) {
        // SHARED libraries only. `neededLibs` also carries the archives the
        // back end auto-injects (win64's libkernel32.a / libuser32.a /
        // libgdi32.a), and a `.a` is not a runtime dependency at all — it is
        // linked in, not loaded. Recording those made every win64 and arm9
        // object link refuse itself. DT_NEEDED / LC_LOAD_DYLIB name a shared
        // object, so that is exactly the test.
        // A framework the module needs goes with the object too
        // (`framework:CoreFoundation`): the link that takes it adds it.
        NSMutableArray<NSString *> *shared = [NSMutableArray array];
        for (NSString *l in needsLines) {
            NSString *base = l.lastPathComponent;
            // …and a win64 DLL: a win64 object link refuses objects that
            // import one, which it cannot record (#1642). As the port.
            if ([base hasSuffix:@".dylib"] || [base hasSuffix:@".so"]
                || [base.lowercaseString hasSuffix:@".dll"]
                || [base rangeOfString:@".so."].location != NSNotFound
                || [l hasPrefix:@"framework:"])
                [shared addObject:l];
        }
        NSString *needSide = [[opts.outputPath stringByDeletingPathExtension]
                                 stringByAppendingPathExtension:@"xtc.needs"];
        if (![[shared componentsJoinedByString:@"\n"] writeToFile:needSide atomically:YES
                                                      encoding:NSUTF8StringEncoding error:NULL]) {
            fprintf(stderr, "xcc: error: cannot write '%s'\n", needSide.UTF8String);
            return 1;
        }
        if (!opts.quiet && shared.count)
            fprintf(stderr, "xcc: needs -> '%s' (%lu librar%s)\n", needSide.UTF8String,
                    (unsigned long)shared.count, shared.count == 1 ? "y" : "ies");
    }
    // -c also keeps the module's IR beside the object (stage 5). The IR is
    // already a serialisable text format with a parser — it crosses a process
    // boundary on EVERY compile, xcc-fe writing it and xcc-cg reading it back —
    // so carrying it costs a file copy rather than a new format. A link that
    // finds these can re-run the inliner across module boundaries, which is what
    // per-object compilation otherwise gives up.
    if (opts.compileOnly) {
        NSString *irSide = [[opts.outputPath stringByDeletingPathExtension]
                               stringByAppendingPathExtension:@"xtc.ir"];
        NSString *irText = [NSString stringWithContentsOfFile:irPath
                                                     encoding:NSUTF8StringEncoding error:NULL];
        if (!writeSidecar(irSide, irText)) return 1;
        if (irText.length && !opts.quiet) fprintf(stderr, "xcc: ir -> '%s'\n", irSide.UTF8String);
    }
    [[NSFileManager defaultManager] removeItemAtPath:ifaceSidecar error:NULL];

    // arm64: a native executable when the output isn't raw assembly (.s/.asm)
    // and isn't stdout — codegen to a temp .s, then clang assembles + links it.
    NSString *outExt = opts.outputPath.pathExtension.lowercaseString;
    BOOL arm64Exe = opts.useArm64Backend && opts.outputPath
        && !([@[@"s", @"asm"] containsObject:outExt ?: @""]);
    // arm9: any non-assembly output is a loader-hosted, position-independent
    // ET_DYN (PIC) — whether spelled `.so` or a bare program name. It links the
    // heap runtime against the device libc.so (DT_NEEDED) and is loaded by the
    // XTOS loader, which resolves the imports. There is no static bare-metal arm9
    // image — the newlib-static path (linkArm9Executable / arm9/runtime/libxt.c)
    // was retired once the loader/PIC path was the only one selected.
    BOOL arm9Pic = opts.useArm9Backend && opts.outputPath
        && !([@[@"s", @"asm"] containsObject:outExt ?: @""]);
    // x86-64: a static-musl native Linux ELF (codegen to a temp .s, then the musl
    // cross-clang assembles + ld.lld links).
    BOOL x86Exe = opts.useX86_64Backend && opts.outputPath
        && !([@[@"s", @"asm"] containsObject:outExt ?: @""]);
    // win64: any non-assembly output is a static PE built by the mingw toolchain.
    BOOL win64Exe = opts.useWin64Backend && opts.outputPath
        && !([@[@"s", @"asm"] containsObject:outExt ?: @""]);
    // wasm32: `.wat` (or .s/.asm) stops after codegen with the WAT text; any
    // other output runs the in-house module build — <out>.wasm plus the .js
    // loader that runs it under Node.js or a browser.
    BOOL wasm32Mod = opts.useWasm32Backend && opts.outputPath
        && !([@[@"wat", @"s", @"asm"] containsObject:outExt ?: @""]);
    NSString *cgOut = opts.outputPath;
    NSString *tmpAsm = nil;
    if (arm64Exe || arm9Pic || x86Exe || win64Exe || wasm32Mod) {
        tmpAsm = [xtcTempDir() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"xtc-%@-%d.%@", base, getpid(),
                                       wasm32Mod ? @"wat" : @"s"]];
        cgOut = tmpAsm;
    }

    // Build xtcg arg list: -m (xt only), -O level, -o output, the .ir.
    NSMutableArray<NSString *> *cgArgs = [NSMutableArray array];
    if (!opts.useArm64Backend && !opts.useM68kBackend && !opts.useArm9Backend
        && !opts.useX86_64Backend && !opts.useWin64Backend
        && !opts.useWasm32Backend && opts.targetName) {
        [cgArgs addObjectsFromArray:@[@"-m", opts.targetName]];
        // Forward the resolved xtc home so xtcg-6502 finds its layout (.lnk) AND
        // its runtime harness / asm tree under the SAME root the driver used —
        // not cwd or a stale /opt/xtc. (feArgs already forwards -H the same way.)
        if (opts.xtcHome) [cgArgs addObjectsFromArray:@[@"-H", opts.xtcHome]];
        // The xt6502 options are all the code generator's business: the quit
        // style edits the startup it wraps round the program, and the rest
        // change or report the functions it emits and where it puts them.
        if (opts.quitLoop) [cgArgs addObjectsFromArray:@[@"-Q", @"loop"]];
        if (opts.useXtcStack) [cgArgs addObject:@"--xtc-stack"];
        if (opts.fnMinBanked > 0)
            [cgArgs addObjectsFromArray:@[@"-Fmb",
                [NSString stringWithFormat:@"%lu", (unsigned long)opts.fnMinBanked]]];
        if (opts.dumpPlacement) [cgArgs addObject:@"-dp"];
        if (opts.dumpUsage) [cgArgs addObject:@"-du"];
    }
    if (opts.useM68kBackend) {
        [cgArgs addObjectsFromArray:@[@"--cpu",
            [NSString stringWithFormat:@"%ld", (long)opts.m68kCpu]]];
        if (opts.m68kHardFloat) [cgArgs addObject:@"--hard-float"];
        if (opts.m68kPic) [cgArgs addObject:@"--pic"];
        // -ss: the stack _start reserves (a library has no _start).
        if (opts.stackSize && !opts.emitLib)
            [cgArgs addObjectsFromArray:@[@"--stack-size",
                [NSString stringWithFormat:@"%lu", (unsigned long)opts.stackSize]]];
        // -fbounds-check, either spelling: every prologue checks its frame (#596).
        if (opts.boundsCheck) [cgArgs addObject:@"--stack-check"];
    }
    if (opts.optimisationLevel > 0) {
        [cgArgs addObject:[NSString stringWithFormat:@"-O%ld",
                           (long)opts.optimisationLevel]];
    } else {
        [cgArgs addObject:@"-O0"];
    }
    if (opts.quiet) [cgArgs addObject:@"-q"];
    // -Wpar-auto: the vectoriser in the code generator reports a plain loop it
    // runs as lanes on one thread.
    if (opts.warnParAuto) [cgArgs addObject:@"-Wpar-auto"];
    // Thread-safe ARC. Forwarded only when the user forced it: left alone, the
    // code generator decides per module ("does anything here spawn a thread?"),
    // which is the answer the driver can't compute — it never sees the IR.
    // Android is plain AAPCS64, not Darwin. A CODEGEN decision, so it must be
    // forwarded here — the LINK is identical either way, which is why getting
    // it wrong prints garbage rather than failing to build.
    // Matrix kernels, -O2+, unless -fno-matmul: arm64 macOS (SME; the kernel
    // checks for SME at run time and leaves the loop to run when it is absent,
    // so a binary built here still runs on M1-M3) and x86-64 Linux (a kernel per
    // vector tier).
    // arm64 without SME (arm64 Linux, the Pi 5): the NEON kernel.
    if (opts.effectiveTarget.matmul
        && !opts.noMatmul && opts.optimisationLevel >= 2)
        [cgArgs addObject:[opts.effectiveTarget.matmul isEqualToString:@"neon"] ? @"--matmul-neon" : @"--matmul"];
    // -fbounds-check=light: the subscript checks bounds-elide leaves inline in
    // loops (-O2+, the arm64, x86-64 and win64 code generators: every arm64
    // row, android and arm64 Linux among them); the debug build keeps them calls.
    NSString *icg = opts.effectiveTarget.codegen;
    if (([icg isEqualToString:@"arm64"] || [icg isEqualToString:@"x86_64"] || [icg isEqualToString:@"win64"])
        && opts.boundsCheck && !opts.boundsReport && opts.optimisationLevel >= 2)
        [cgArgs addObject:@"--inline-checks"];
    // The row's calling convention and atomics (the target table). AAPCS64 is
    // Android's (and arm64 Linux's); Darwin's is the code generator's default.
    // Android's minSdk floor is plain armv8-a, so the LSE atomics Apple
    // Silicon always has are not available. The emulator on an arm64 Mac HAS
    // them, which is why this cannot be found by running there — the NDK
    // assembler refusing them is the only signal.
    XTTarget *cgRow = opts.effectiveTarget;
    if ([cgRow.abi isEqualToString:@"aapcs64"])
        [cgArgs addObject:@"--aapcs64-abi"];
    if ([cgRow.cpu isEqualToString:@"arm64"] && !cgRow.lseAtomics)
        [cgArgs addObject:@"--no-lse-atomics"];
    if ([cgRow.cpu isEqualToString:@"arm64"] && cgRow.rotateChain)
        [cgArgs addObject:@"--rotate-chains"];
    if ([cgRow.cpu isEqualToString:@"arm64"] && [cgRow.matmul isEqualToString:@"sme"])
        [cgArgs addObject:@"--matmul-select"];
    if ([cgRow.cpu isEqualToString:@"arm64"] && cgRow.loopAlign)
        {
        [cgArgs addObject:@"--loop-align"];
        [cgArgs addObject:[NSString stringWithFormat:@"%lu", (unsigned long)cgRow.loopAlign]];
        }
    // The x86-64 vector level. With no -m flag it is `auto`: runtime SIMD
    // dispatch, base code plus AVX2 clones picked at load, so one binary runs
    // the widest unit the machine has and still runs everywhere.
    // Only for an executable built in one invocation: a `-c` object or a
    // library carries its own constructor table, and two of those in one
    // link collide, so they default to the single base version.
    if (opts.useX86_64Backend || opts.useWin64Backend)
        {
        NSString* lvl = opts.simdLevel ?: ((opts.compileOnly || opts.emitLib) ? nil : @"auto");
        if (lvl)
            [cgArgs addObject:[@"--simd=" stringByAppendingString:lvl]];
        }
    // The arm64 float level, the same way: `auto` (float dispatch, ARMv8.0 code
    // plus FEAT_FP16 clones picked at load) for an executable built in one
    // invocation, else the row's level unless a flag names one.
    if ([cgRow.cpu isEqualToString:@"arm64"])
        {
        NSString* lvl = opts.simdLevel ?: ((opts.compileOnly || opts.emitLib) ? nil : @"auto");
        if (lvl)
            [cgArgs addObject:[@"--simd=" stringByAppendingString:lvl]];
        }
    if (opts.threadSafeARC == 1)      [cgArgs addObject:@"--thread-safe-arc"];
    else if (opts.threadSafeARC == 0) [cgArgs addObject:@"--no-thread-safe-arc"];
    // The class-array arena (#636 3b) sits low: a glibc program is PIE, and
    // a static one is linked above it (ELF_VBASE). As the port.
    if (opts.useX86_64Backend) [cgArgs addObject:@"--class-arena"];
    // Every arm9 output is position-independent, so `-S` shows the PIC asm the
    // link would assemble, as the shipped driver's does.
    if (opts.useArm9Backend) [cgArgs addObject:@"--pic"];
    if (opts.emitLib) [cgArgs addObject:@"--emit-lib"];  // L1: keep + export the public class API
    // -c: an object's functions are all potentially called from another object,
    // so cross-function DCE must not treat "nothing here calls it" as dead.
    if (opts.compileOnly) [cgArgs addObject:@"--object"];
    // A program whose link takes other objects keeps the class-name root.
    else if (!opts.emitLib && linkJoinsObjects(opts)) [cgArgs addObject:@"--keep-class-root"];
    // wasm32 app that #imports .wasm libraries: the code generator must
    // export the runtime/memory/table surface the loader wires each library
    // to (and resolve library symbols through package imports). The
    // dispatcher is the only party that knows the dep list — it read the
    // front end's `.needs` sidecar.
    // --stack-size: the wasm32 app's shadow stack (a library uses the app's).
    if (opts.useWasm32Backend && !opts.emitLib && opts.stackSize)
        [cgArgs addObjectsFromArray:@[@"--stack-size",
            [NSString stringWithFormat:@"%lu", (unsigned long)opts.stackSize]]];
    if (opts.useWasm32Backend && !opts.emitLib) {
        for (NSString *lib in neededLibs) {
            if ([lib.pathExtension isEqualToString:@"wasm"]) {
                [cgArgs addObject:@"--link-libs"];
                break;
            }
        }
    }
    // Target-specific options (-x-<arch>,<opt>...): forward the ones for THIS
    // arch verbatim; sets for other arches were validated then ignored.
    {
        NSString *archKey = opts.useWasm32Backend ? @"wasm32" : nil;
        NSArray<NSString *> *xopts = archKey ? opts.targetOptions[archKey] : nil;
        if (xopts.count)
            [cgArgs addObject:[NSString stringWithFormat:@"-x-%@,%@",
                archKey, [xopts componentsJoinedByString:@","]]];
    }
    if (cgOut) [cgArgs addObjectsFromArray:@[@"-o", cgOut]];
    [cgArgs addObject:irPath];

    int cgRc = runChild(cgTool, cgArgs);
    // -Wct-audit (#1040): before the IR goes. arm64 and x86-64.
    if (cgRc == 0 && opts.warnCtAudit && cgOut) {
        NSString *irText = [NSString stringWithContentsOfFile:irPath encoding:NSUTF8StringEncoding error:NULL];
        NSString *asmText = [NSString stringWithContentsOfFile:cgOut encoding:NSUTF8StringEncoding error:NULL];
        if (irText && asmText)
            ctAudit(irText, asmText, opts.effectiveTarget.codegen);
    }

    // Clean up the intermediate .ir unless verbose (keeps it for debugging).
    if (!opts.verbose) {
        [[NSFileManager defaultManager] removeItemAtPath:irPath error:NULL];
    } else {
        fprintf(stderr, "xcc: intermediate IR kept at '%s'\n", irPath.UTF8String);
    }
    if (cgRc != 0) {
        if (tmpAsm) [[NSFileManager defaultManager] removeItemAtPath:tmpAsm error:NULL];
        return cgRc < 0 ? 1 : cgRc;
    }
    // arm9 `-S` writes the asm a link would assemble: a program's `main` is
    // the renamed `xt_main` the runtime calls. A library or an object keeps it.
    if (opts.useArm9Backend && !arm9Pic && cgOut && !opts.emitLib && !opts.compileOnly) {
        NSString *s = [NSString stringWithContentsOfFile:cgOut encoding:NSUTF8StringEncoding error:NULL];
        if (s) [renameArm9MainSymbol(s) writeToFile:cgOut atomically:YES
                                            encoding:NSUTF8StringEncoding error:NULL];
    }
    // -S on a native row: the libraries and frameworks the module imports go
    // at the head of the assembly, one `xcc-needs:` line each in the target's
    // comment syntax, so building that .s again (which has no front end) still
    // links them. As the port (#1356).
    if (cgOut && !tmpAsm && needsLines.count && !opts.emitLib && !opts.compileOnly
        && (opts.useArm64Backend || opts.useX86_64Backend || opts.useWin64Backend)
        && [@[@"s", @"asm"] containsObject:outExt ?: @""]) {
        NSString *s = [NSString stringWithContentsOfFile:cgOut encoding:NSUTF8StringEncoding error:NULL];
        if (s) {
            NSString *lead = (opts.useX86_64Backend || opts.useWin64Backend) ? @"# xcc-needs: " : @"// xcc-needs: ";
            NSMutableString *head = [NSMutableString string];
            // Not the shared runtime: the link adds that itself, for the .s
            // as for the source. By its name, as the port.
            for (NSString *l in needsLines) {
                NSString *lb = l.lastPathComponent;
                if ([lb hasPrefix:@"libRuntime."] || [lb hasPrefix:@"libRuntimeSupport."]) continue;
                [head appendFormat:@"%@%@\n", lead, l];
            }
            if (head.length) {
                [head appendString:s];
                [head writeToFile:cgOut atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            }
        }
    }
    if (arm64Exe || arm9Pic || x86Exe || win64Exe || wasm32Mod) {
        // --emit-apk is an Android-only packaging step. Silently producing a
        // plain executable for it would look like it worked.
        if (opts.emitApk && !opts.androidTarget) {
            fprintf(stderr, "xcc: error: --emit-apk requires -A android\n");
            return 1;
        }
        // The arm64 ELF link (android, arm64 Linux) has no object merge in this
        // driver: a -Wl,x.o / -Xlinker lib.a would be left out without a word
        // and its code undefined at run time. The port merges them (its
        // ElfLinkArm64); refused here until this driver has one.
        if ([opts.effectiveTarget.exeFormat isEqualToString:@"elf-pie"] && !opts.compileOnly
            && linkJoinsObjects(opts)) {
            fprintf(stderr, "xcc: error: objects and archives (-Wl,x.o, -Xlinker lib.a) are not "
                            "linked for '%s' by this driver — the link would silently omit them.\n",
                    opts.effectiveTarget.name.UTF8String);
            return 1;
        }
        if ([opts.effectiveTarget.exeFormat isEqualToString:@"elf-pie"] && !opts.compileOnly) {
            NSArray<NSString *> *lls = elfArm64LinkLibraries(opts);
            if (!lls) return 1;
            if (lls.count) {
                NSMutableArray<NSString *> *all = [neededLibs mutableCopy] ?: [NSMutableArray array];
                for (NSString *l in lls) if (![all containsObject:l]) [all addObject:l];
                neededLibs = all;
            }
        }
        int linkRc = wasm32Mod
            ? linkWasm32Module(argv0, opts, tmpAsm, opts.outputPath, neededLibs, ifaceJson)
            : arm9Pic
            ? linkArm9Shared(argv0, opts, tmpAsm, opts.outputPath, neededLibs, ifaceJson)
            : win64Exe
            ? linkWin64Executable(argv0, opts, tmpAsm, opts.outputPath, neededLibs, ifaceJson)
            // `-c` must reach linkX86_64Executable, which is where the object
            // path lives — the -shared and dynamic-exe variants are LINKS, and
            // a compile that imported a library was being routed into one of
            // them and handed the `.xtc.iface` to ld.lld ("unknown file type").
            : (x86Exe && opts.emitLib && !opts.compileOnly)
            ? linkX86_64Shared(argv0, opts, tmpAsm, opts.outputPath, ifaceJson, neededLibs)
            : (x86Exe && x86GlibcLink(opts, neededLibs) && !opts.compileOnly)
            ? linkX86_64Glibc(argv0, opts, tmpAsm, nil, opts.outputPath, neededLibs)
            : (x86Exe && neededLibs.count > 0 && !opts.compileOnly)
            ? linkX86_64Dynamic(argv0, opts, tmpAsm, opts.outputPath, neededLibs)
            : x86Exe
            ? linkX86_64Executable(argv0, opts, tmpAsm, opts.outputPath)
            // `-A android --emit-lib` used to land HERE, because android rides
            // the arm64 back end and the android branch lives inside
            // linkArm64Executable — which this arm goes around. The result was
            // a Mach-O dylib written to a `.so`, for a target that cannot load
            // one: silently the wrong FORMAT, which nothing downstream would
            // have told you either. A loud refusal until the real thing exists
            // (an android .so is its own link: no glue, no crt, exported API,
            // soname + the base DT_NEEDED set).
            : ([opts.effectiveTarget.exeFormat isEqualToString:@"elf-pie"] && opts.emitLib && !opts.compileOnly)
            ? linkAndroidShared(argv0, opts, tmpAsm, opts.outputPath, ifaceJson, neededLibs)
            : (opts.useArm64Backend && opts.emitLib && !opts.compileOnly)
            ? linkArm64Shared(argv0, opts, tmpAsm, opts.outputPath, ifaceJson, neededLibs)
            : linkArm64Executable(argv0, opts, tmpAsm, opts.outputPath, neededLibs);
        if (!opts.verbose) [[NSFileManager defaultManager] removeItemAtPath:tmpAsm error:NULL];
        return linkRc < 0 ? 1 : linkRc;
    }
    return cgRc < 0 ? 1 : cgRc;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
    // Record where THIS binary is so the support tree is found relative to
    // it — an installed compiler must not need the current directory to
    // locate its own libraries. argv[0] is only what the caller typed (plain
    // `xcc` from PATH names no directory), so the OS is asked (_NSGetExecutablePath, /proc/self/exe). As the
    // port's selfPath (#61).
    static char selfBuf[4096];
#if defined(__APPLE__)
    uint32_t selfSize = (uint32_t)sizeof selfBuf;
    if (_NSGetExecutablePath(selfBuf, &selfSize) == 0)
        argv[0] = selfBuf;
#else
    // Linux (the GNUstep build): the kernel's answer.
    ssize_t selfLen = readlink("/proc/self/exe", selfBuf, sizeof selfBuf - 1);
    if (selfLen > 0)
        {
        selfBuf[selfLen] = 0;
        argv[0] = selfBuf;
        }
#endif
    [XTCommandLineOptions setExecutablePath:argv[0]];
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "-v") == 0 || strcmp(argv[i], "--version") == 0) {
                // The build identity, not just the release number. "Is the
                // fix in this install?" was otherwise only answerable by
                // running a repro against it.
                printf("xcc %s (%s, %s)\n", XTC_VERSION, XTC_BUILD_ID, XTC_BUILD_DATE);
                return 0;
            }
        }

        XTCommandLineOptions *opts = [XTCommandLineOptions parseArgc:argc argv:argv];
        if (!opts) return 1;
        xtcKeepTempDir = opts.verbose;
        gPortableRpath = opts.portableRpath;

        // --print-target: the row the command line names, and nothing else.
        // Without -A it is the host's default target, as the port reports it.
        if (opts.printTarget) {
            XTTarget *row = opts.effectiveTarget;
            fputs(row.describe.UTF8String, stdout);
            return 0;
        }
        // --print-3p-dir: the compiler's OWN third-party tree, <home>/3p (an
        // install's <prefix>/3p), the first it searches after $XCC_3P, whether
        // or not it exists yet. Scripts that install a library for this
        // compiler ask here (owner 2026-10-31: each install has its own 3p).
        if (opts.print3pDir) {
            NSString *support = resolveSupportRoot(argv[0], opts);
            NSString *home = [support hasSuffix:@"/lib/xc"]
                                 ? [[support stringByDeletingLastPathComponent] stringByDeletingLastPathComponent]
                                 : [support stringByDeletingLastPathComponent];
            // Absolute, with `..` resolved, so a script can use it as is.
            NSURL *u = [[NSURL fileURLWithPath:[home stringByAppendingPathComponent:@"3p"]] URLByStandardizingPath];
            printf("%s\n", u.path.UTF8String);
            return 0;
        }

        // --emit-app (#1182) and the options that only an app package takes.
        {
            BOOL appleExe = opts.useArm64Backend && !opts.androidTarget
                            && [opts.effectiveTarget.exeFormat isEqualToString:@"macho"];
            if (opts.emitApp && !appleExe) {
                fprintf(stderr, "xcc: error: --emit-app packages a macOS or iOS app and needs the macOS target, -A ios or -A ios-sim\n");
                return 1;
            }
            if (opts.emitApp && (opts.compileOnly || opts.emitLib)) {
                fprintf(stderr, "xcc: error: --emit-app packages an executable; it does not combine with -c or --emit-lib\n");
                return 1;
            }
            if (opts.provisioningProfile && !opts.emitApp) {
                fprintf(stderr, "xcc: error: --provisioning-profile goes into an app bundle and needs --emit-app\n");
                return 1;
            }
            if (opts.plistMerges.count && !opts.emitApp) {
                fprintf(stderr, "xcc: error: --plist-merge builds an app's Info.plist and needs --emit-app\n");
                return 1;
            }
            if ((opts.appServices.count || opts.appDaemons.count) && (!opts.emitApp || opts.applePlatform)) {
                fprintf(stderr, "xcc: error: --app-service and --app-daemon put a launchd service in a macOS app and need --emit-app for macOS\n");
                return 1;
            }
            if (opts.appExtensions.count && (!opts.emitApp || opts.applePlatform == nil)) {
                fprintf(stderr, "xcc: error: --app-extension puts a worker in an iOS app extension and needs --emit-app for -A ios or -A ios-sim\n");
                return 1;
            }
            if (opts.bundleId && !opts.emitApp && !(opts.androidTarget && opts.emitApk)) {
                fprintf(stderr, "xcc: error: --bundle-id names an app and needs --emit-app or -A android --emit-apk\n");
                return 1;
            }
            if (opts.bundleId && opts.androidTarget && opts.emitApk) {
                // An APK's package is a Java package name (#1216).
                NSArray<NSString *> *parts = [opts.bundleId componentsSeparatedByString:@"."];
                BOOL ok = parts.count >= 2;
                for (NSString *p in parts) {
                    if (!ok) break;
                    if (p.length == 0) { ok = NO; break; }
                    for (NSUInteger k = 0; k < p.length; k++) {
                        unichar ch = [p characterAtIndex:k];
                        BOOL letter = (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z');
                        BOOL digit = ch >= '0' && ch <= '9';
                        if (!(letter || (k > 0 && (digit || ch == '_')))) { ok = NO; break; }
                    }
                }
                if (!ok) {
                    fprintf(stderr, "xcc: error: --bundle-id '%s' is not an Android package name: two or more parts separated by dots, "
                                    "each a letter followed by letters, digits or underscores (net.example.app)\n", opts.bundleId.UTF8String);
                    return 1;
                }
            }
            if ((opts.withLibs.count || opts.libName || opts.withDex || opts.manifestAttrs.count || opts.manifestFragments.count
                 || opts.ipcService || opts.ipcPeer || opts.minSdk > 0)
                && !(opts.androidTarget && opts.emitApk)) {
                fprintf(stderr, "xcc: error: --with-lib, --lib-name, --with-dex, --manifest-attr, --manifest-fragment, "
                                "--ipc-service, --ipc-peer and --min-sdk package an APK and need -A android --emit-apk\n");
                return 1;
            }
            if (opts.usesPermissions.count && !(opts.androidTarget && opts.emitApk) && !opts.emitApp) {
                fprintf(stderr, "xcc: error: --uses-permission packages a permission into an app and needs "
                                "-A android --emit-apk or --emit-app\n");
                return 1;
            }
            // --emit-app (#1884): the bundle is built beside its target, under a
            // name of its own, and the link writes the executable straight into
            // it; emitAppBundle then swaps it in whole. An existing bundle is
            // replaced, a failed build leaves it as it was, and a running copy
            // of the old one keeps its files.
            if (opts.emitApp) {
                NSString *app = appBundlePath(opts.outputPath ?: @"a.out");
                NSString *stage = appStagePath(app);
                NSFileManager *fm = [NSFileManager defaultManager];
                [fm removeItemAtPath:stage error:NULL];
                NSString *exeDir = opts.applePlatform ? stage : [stage stringByAppendingPathComponent:@"Contents/MacOS"];
                [fm createDirectoryAtPath:exeDir withIntermediateDirectories:YES attributes:nil error:NULL];
                gAppStage = stage;
                atexit(removeAppStage);
                [opts linkAppAt:[exeDir stringByAppendingPathComponent:app.lastPathComponent.stringByDeletingPathExtension]];
            }
        }

        // arm9 links against a device sysroot that lives in ANOTHER repo, so it
        // is vendored into the install (lib/xc/arm9-sysroot) and added here as
        // a default -L. Without it arm9 would be the one target that needs an
        // extra flag to build a simple program. An explicit -L still wins: this
        // is appended, so it is only consulted after the user's own paths.
        if (opts.useArm9Backend) {
            NSString *sup = [XTCommandLineOptions resolveSupportRoot:opts.xtcHome];
            NSString *vend = [sup stringByAppendingPathComponent:@"arm9-sysroot"];
            BOOL isDir = NO;
            if (sup && [[NSFileManager defaultManager] fileExistsAtPath:vend
                                                           isDirectory:&isDir] && isDir)
                [opts addLibraryPath:vend];
        }

        if (opts.dumpLayout) {
            // A 6502 layout, named by -m or the 6502 target's default; never
            // a silent fallback for a target that has none (the host when no
            // -A is given). As the port.
            if (!opts.namedModel && (opts.useArm64Backend || opts.useArm9Backend
                    || opts.useX86_64Backend || opts.useWin64Backend
                    || opts.useWasm32Backend || opts.useM68kBackend)) {
                fprintf(stderr, "xcc: error: --dump-layout draws a 6502 memory layout: "
                                "name one with -m <layout>, or -A 6502 for the default\n");
                return 1;
            }
            XTMemoryModel *m = opts.memoryModel;
            if (!m) {
                fprintf(stderr, "xcc: error: --dump-layout requires -m <model>\n");
                return 1;
            }
            printf("%s", m.generateMemoryMapDiagram.UTF8String);
            return 0;
        }

        // The IR pipeline is the only path: xtc is a thin dispatcher that
        // runs xtc-fe (→ IR text) then xtcg-<arch> (→ asm/xex), with an arm64
        // executable finished by clang. (The legacy AST codegen was retired —
        // the IR backend strictly outperformed it on every measured 6502
        // program and is the sole arm64 backend.)
        return dispatchIRPipeline(argv[0], opts);
    }
}
