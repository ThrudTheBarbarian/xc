#!/bin/sh
# check_library_exports.sh — every public UXKit class is in every target's library.
#
# The prebuilt library (install.sh, `xcc --emit-lib UXKit.xc`) holds what UXKit.xc imports, directly
# or through other files, for that target.  A public class in a file nothing imports builds and tests
# fine from source, but a `#use <UXKit>` client gets "Undefined identifier" for it (UXSavePanel and
# UXFileIO once, UXDocPrint later).  One that only a platform's driver imports is in that platform's
# library and no other (UXAuthSession was only in the macOS, iOS and Linux libraries), so a client
# builds for one target and not the next.
#
#     sh check_library_exports.sh                  the sources: follows every #import "…" from UXKit.xc
#                                                  that is not under an #if, and fails for any UX*.xc
#                                                  it does not reach that is not listed below
#     sh check_library_exports.sh --lib <library>  also a built library (.dylib, .so, .dll or .wasm):
#                                                  its embedded interface must name every class those
#                                                  files declare outside an #if
#
# install.sh runs it before building, and with --lib on each target's library before installing it.
# It also lists, as an advisory, library globals the apps use that have no accessor (a library
# interface does not carry globals yet).
here=$(cd "$(dirname "$0")" && pwd)
# Files that are deliberately not in the library, and why:
#   UXAbi.xc    the CLIENT half of the version gate: a client imports it, the library must not
#   UXBoot.xc   test scaffolding that starts the GEM window server under qemu; no app uses it
#   UXRscJson.xc a build-time converter (JSON forms to rsc) for the uxrsc tool and the tests
NOT_IN_LIBRARY="UXAbi.xc UXBoot.xc UXRscJson.xc"
# Files that are in one platform's library only: its driver, its drawing backend and its system
# headers.  They are the platform's implementation, which a client reaches through UXKit's own
# classes.  UXGLProtos.xc is GL's declarations for a target whose GL is not linked in (UXGL.xc's
# #else); install.sh ships it to clients as UXGL.xc.
PLATFORM_ONLY="UXAppKitDriver.xc UXCocoaGraphics.xc
  UXIosDriver.xc UXIosGraphics.xc
  UXAndroidDriver.xc UXAndroidGraphics.xc
  UXGtkDriver.xc UXCairoGraphics.xc
  UXWin32Driver.xc UXGdiGraphics.xc UXGdiPlus.xc UXWin32.h.xc UXWin32Acc.xc UXWebView2.xc
  UXWebDriver.xc UXCanvasGraphics.xc UXWeb.h.xc
  UXGemDriver.xc UXGemGraphics.xc UXGem.h.xc UXRscGem.xc
  UXGLProtos.xc"
libs=
while [ $# -gt 0 ]; do
  case $1 in
    --lib) [ -f "$2" ] || { echo "check_library_exports: no library $2"; exit 1; }; libs="$libs$2
"; shift 2 ;;
    *) echo "usage: sh check_library_exports.sh [--lib <library>]..."; exit 2 ;;
  esac
done
python3 - "$here" "$NOT_IN_LIBRARY" "$PLATFORM_ONLY" "$libs" <<'EOF'
import json, os, re, sys
here, skip, platform = sys.argv[1], set(sys.argv[2].split()), set(sys.argv[3].split())
libs = [l for l in sys.argv[4].split("\n") if l]

def lines_outside_if(src):
    # Each line with whether it sits under an #if/#ifdef/#ifndef (at any depth).
    depth = 0
    for line in src.splitlines():
        s = line.strip()
        if re.match(r"#\s*if", s):
            depth += 1
        elif re.match(r"#\s*endif", s):
            depth = max(0, depth - 1)
        yield line, depth > 0

def source(f):
    with open(os.path.join(here, f), errors="ignore") as fh:
        return fh.read()

def reach(follow_conditional):
    seen, stack = set(), ["UXKit.xc"]
    while stack:
        f = stack.pop()
        if f in seen or not os.path.exists(os.path.join(here, f)):
            continue
        seen.add(f)
        for line, cond in lines_outside_if(source(f)):
            m = re.match(r'\s*#import\s+"([^"]+)"', line)
            if m and (follow_conditional or not cond):
                stack.append(m.group(1))
    return seen

seen = reach(True)       # what some target's library holds
everywhere = reach(False)  # what every target's library holds
public = sorted(f for f in os.listdir(here) if re.match(r"UX[A-Za-z0-9_.]*\.xc$", f) and not f.endswith("_test.xc"))
bad = False
for f in public:
    if f in skip or f in platform:
        continue
    if f not in seen:
        print(f"check_library_exports: {f} is public but not in the library: import it in UXKit.xc, or list it in NOT_IN_LIBRARY with the reason")
        bad = True
    elif f not in everywhere:
        print(f"check_library_exports: {f} is public but only some targets' libraries have it (imported only under an #if): import it in UXKit.xc outside any #if, or list it in PLATFORM_ONLY with the reason")
        bad = True
for f in sorted(skip):
    if f in seen:
        print(f"check_library_exports: {f} is listed as not in the library, but UXKit.xc reaches it: drop it from NOT_IN_LIBRARY")
        bad = True
for f in sorted(platform):
    if f in everywhere:
        print(f"check_library_exports: {f} is listed as PLATFORM_ONLY, but UXKit.xc imports it for every target: drop it from PLATFORM_ONLY")
        bad = True
if bad:
    sys.exit(1)
shared = [f for f in public if f in everywhere]
print(f"== library-exports: OK ({len(shared)} public files in every target's library, {len(platform)} platform-only, {len(skip)} left out on purpose) ==")

# The classes every library must name: those the shared files declare outside an #if.
classes = {}
for f in shared:
    for line, cond in lines_outside_if(source(f)):
        m = re.match(r"class\s+([A-Za-z_]\w*)", line)
        if m and not cond:
            classes.setdefault(m.group(1), f)

def interface(path):
    # The interface --emit-lib embeds (a Mach-O or ELF section, a PE section, a wasm custom section)
    # is the module's JSON text; its keys are written sorted, so it starts with {"abi":.
    with open(path, "rb") as fh:
        b = fh.read()
    i = b.find(b'{"abi":')
    while i >= 0:
        try:
            d = json.JSONDecoder().raw_decode(b[i:].decode("utf-8", "replace"))[0]
            if isinstance(d, dict) and "classes" in d:
                return d
        except ValueError:
            pass
        i = b.find(b'{"abi":', i + 1)
    return None

for path in libs:
    d = interface(path)
    if d is None:
        print(f"check_library_exports: {path} carries no interface")
        sys.exit(1)
    named = {c.get("name") for c in d.get("classes", [])}
    missing = sorted(c for c in classes if c not in named)
    for c in missing:
        print(f"check_library_exports: {path}: the interface has no {c} ({classes[c]}); a #use <UXKit> client cannot name it")
    if missing:
        sys.exit(1)
    print(f"== library-exports: {os.path.basename(path)}: OK (its interface names all {len(classes)} public classes) ==")

# Advisory: a library interface does not yet carry global variables, so a `#use <UXKit>` client
# reaches the toolkit's state only through accessors (UXApplication.shared(), UXPasteboard.general(),
# UXEvent.commandModifier()).  List every library global that code outside the toolkit (the apps in
# this tree) names and that no method returns, so a new one gets an accessor.  It does not fail:
# an app built from source may use an internal global on purpose (Rocks's tests set gDriver).
decl = re.compile(r'^[ \t]*(?:static\s+|const\s+)*[A-Za-z_][\w$<>]*\s*\**\s+(g[A-Z]\w*)\s*(?:\[[^\]]*\])?\s*[=;]', re.M)
lib = {}
for f in seen:
    if not re.match(r"UX[A-Za-z0-9_]*\.xc$", f):
        continue
    with open(os.path.join(here, f), errors="ignore") as fh:
        src = fh.read()
    for g in decl.findall(src):
        lib.setdefault(g, f)
    for g in re.findall(r'\breturn\s+(g[A-Z]\w*)\b', src):
        lib.setdefault("@" + g, f)
apps = os.path.normpath(os.path.join(here, "..", "..", "apps"))
used = {}
names = re.compile(r'\b(g[A-Z]\w*)\b')
for dp, dn, fn in os.walk(apps):
    dn[:] = [d for d in dn if not d.startswith(".") and d not in ("build", "node_modules")]
    for name in fn:
        if not name.endswith(".xc"):
            continue
        with open(os.path.join(dp, name), errors="ignore") as fh:
            for g in set(names.findall(fh.read())):
                if g in lib:
                    used.setdefault(g, os.path.relpath(os.path.join(dp, name), apps))
bare = sorted(g for g in used if "@" + g not in lib)
for g in bare:
    print(f"check_library_exports: note: {g} ({lib[g]}) is used by apps/{used[g]} and has no accessor; a #use <UXKit> client cannot reach it")
print(f"== library-globals: {len(used)} toolkit globals used by apps, {len(bare)} without an accessor (advisory) ==")
EOF
