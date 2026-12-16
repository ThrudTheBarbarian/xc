#!/bin/sh
# check_library_exports.sh — every public UXKit source file is part of the library.
#
# The prebuilt library (install.sh, `xcc --emit-lib UXKit.xc`) holds exactly what UXKit.xc imports,
# directly or through other files.  A public class in a file nothing imports builds and tests fine
# from source, but a `#use <UXKit>` client gets "Undefined identifier" for it (UXSavePanel and
# UXFileIO once, UXDocPrint later).  This follows every #import "…" from UXKit.xc, whatever #if it
# sits under (a per-target import still counts), and fails for any UX*.xc it does not reach that is
# not listed below with its reason.  install.sh runs it before building.  It also lists, as an advisory,
# library globals the apps use that have no accessor (a library interface does not carry globals yet).
here=$(cd "$(dirname "$0")" && pwd)
# Files that are deliberately not in the library, and why:
#   UXAbi.xc    the CLIENT half of the version gate: a client imports it, the library must not
#   UXBoot.xc   test scaffolding that starts the GEM window server under qemu; no app uses it
#   UXRscJson.xc a build-time converter (JSON forms to rsc) for the uxrsc tool and the tests
#   UXPartBundle.xc, UXPartPlugin.xc  loadAsyncThen takes a block, which a library interface cannot carry
#               yet (the client fails "unsupported: type Blk$..."); apps import UXPartBundle.xc from source
NOT_IN_LIBRARY="UXAbi.xc UXBoot.xc UXRscJson.xc UXPartBundle.xc UXPartPlugin.xc"
python3 - "$here" "$NOT_IN_LIBRARY" <<'EOF'
import os, re, sys
here, skip = sys.argv[1], set(sys.argv[2].split())
seen, stack = set(), ["UXKit.xc"]
while stack:
    f = stack.pop()
    if f in seen or not os.path.exists(os.path.join(here, f)):
        continue
    seen.add(f)
    with open(os.path.join(here, f), errors="ignore") as fh:
        stack += re.findall(r'#import\s+"([^"]+)"', fh.read())
public = sorted(f for f in os.listdir(here) if re.match(r"UX[A-Za-z0-9_]*\.xc$", f))
missing = [f for f in public if f not in seen and f not in skip]
stale = [f for f in skip if f in seen]
for f in missing:
    print(f"check_library_exports: {f} is public but not in the library: import it in UXKit.xc, or list it in NOT_IN_LIBRARY with the reason")
for f in stale:
    print(f"check_library_exports: {f} is listed as not in the library, but UXKit.xc reaches it: drop it from NOT_IN_LIBRARY")
if missing or stale:
    sys.exit(1)
print(f"== library-exports: OK ({len(public) - len(skip)} public files in the library, {len(skip)} left out on purpose) ==")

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
