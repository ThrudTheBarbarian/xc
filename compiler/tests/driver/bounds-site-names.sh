#!/bin/bash
# bounds-site-names.sh — every check site in a checked build names the user's
# source (#1077). A check's site string ("file:line:col") is what a failed
# check prints. Some were `?:0:0` (a call through a block field in another
# object: the `invoke` node it became had no position) or named a function
# the compiler wrote (`<conformance-helper>:4:20`, `<synth-description>:0:0`),
# whose accesses need no check. The site strings are read out of the -S
# output (where they are .byte runs) for fixtures that reach each case:
# RunLoop's timer._fire() and an indirect callee's shapes, under both check
# modes, at -O0 and -O3. Each compiler in XCCS is checked.
#
#   bash tests/driver/bounds-site-names.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XCCS=${XCCS:-"$ROOT/bin/$XC_PLAT/xcc $ROOT/bin/$XC_PLAT/xcc-xc"}
fail=0
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/sites.py" <<'PY'
import re, sys
data = bytearray()
for line in open(sys.argv[1]):
    m = re.match(r'\s*\.byte\s+(.*)', line)
    if m:
        for b in m.group(1).split(','):
            try: data.append(int(b.strip(), 0) & 0xff)
            except ValueError: pass
    else:
        data.append(0)
sites = [m.group(0).decode() for m in re.finditer(rb'[A-Za-z0-9_<>?.\-]+:\d+:\d+', bytes(data))]
bad = sorted(set(s for s in sites if s.startswith('?') or s.startswith('<')))
print(len(sites), ' '.join(bad))
PY
for XCC in $XCCS; do
    [ -x "$XCC" ] || { echo "bounds-site-names: $XCC is not built"; exit 2; }
    X=$(basename "$XCC")
    for f in runloop_basic indirect_callee_shapes; do
        for mode in -fbounds-check=light -fbounds-check; do
            for o in -O0 -O3; do
                if ! "$XCC" -H "$ROOT" -q -A arm64 $mode $o -S -o "$W/out.s" "tests/fixtures/$f.xc" > "$W/err.txt" 2>&1; then
                    echo "FAIL [$X] $f $mode $o: $(head -c 200 "$W/err.txt")"; fail=1; continue
                fi
                read -r n bad <<< "$(python3 "$W/sites.py" "$W/out.s")"
                [ "${n:-0}" -gt 0 ] || { echo "FAIL [$X] $f $mode $o: no check sites found"; fail=1; continue; }
                [ -z "${bad:-}" ] || { echo "FAIL [$X] $f $mode $o: sites not naming the source: $bad"; fail=1; }
            done
        done
    done
    [ "$fail" = 0 ] && echo "bounds-site-names: $X ok"
done
[ "$fail" = 0 ] && echo "bounds-site-names: ok" || echo "bounds-site-names: FAILED"
exit $fail
