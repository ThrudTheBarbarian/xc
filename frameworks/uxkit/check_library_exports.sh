#!/bin/sh
# check_library_exports.sh — every public UXKit source file is part of the library.
#
# The prebuilt library (install.sh, `xcc --emit-lib UXKit.xc`) holds exactly what UXKit.xc imports,
# directly or through other files.  A public class in a file nothing imports builds and tests fine
# from source, but a `#use <UXKit>` client gets "Undefined identifier" for it (UXSavePanel and
# UXFileIO once, UXDocPrint later).  This follows every #import "…" from UXKit.xc, whatever #if it
# sits under (a per-target import still counts), and fails for any UX*.xc it does not reach that is
# not listed below with its reason.  install.sh runs it before building.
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
EOF
