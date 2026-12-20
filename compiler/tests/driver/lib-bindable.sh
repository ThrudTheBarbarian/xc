#!/bin/bash
# lib-bindable.sh — an xc library's interface lists the standard-library files
# it compiles as its own copies, with the classes and protocols each declares
# (`bindable`, #1762): what a client built from other sources of one of them
# compares its declarations against before it binds the library's bodies.
# Prelude files are there: Map.xc with its Map class, Log.xc with its Logger
# protocol.
#
#   bash tests/driver/lib-bindable.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
REF=bin/$PLAT/xcc; XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
printf 'u32 libfn(u32 v) { Map* m = new Map(); m.set((Hashable*)String.withCString("k"), (Object*)String.withCString("v")); return v + m.count(); }\n' > "$W/Bind.xc"
fail=0
for c in "$REF" "$XC"; do
    [ -x "$c" ] || continue
    C=$(basename "$c"); mkdir -p "$W/$C"
    "$c" -q -O2 -H . --emit-lib -o "$W/$C/libBind.$EXT" "$W/Bind.xc" > "$W/out" 2>&1 \
        || { echo "FAIL lib-bindable: $C does not build the library"; head -3 "$W/out"; fail=1; continue; }
    got=$(python3 - "$W/$C/libBind.$EXT" <<'PY'
import json, re, sys
b = open(sys.argv[1], "rb").read()
k = b.find(b'"bindable"')
if k < 0:
    print("no bindable"); sys.exit()
for m in reversed([m.start() for m in re.finditer(rb"\{", b[:k])]):
    try:
        end = b.index(b"\x00", m)
        o = json.loads(b[m:end].decode())
    except Exception:
        continue
    if "bindable" in o:
        cls = [c.get("name") for c in o["bindable"].get("Map.xc", {}).get("classes", [])]
        pro = [c.get("name") for c in o["bindable"].get("Log.xc", {}).get("protocols", [])]
        print("ok" if "Map" in cls and "Logger" in pro else "Map.xc's classes %r, Log.xc's protocols %r" % (cls, pro))
        sys.exit()
print("no interface")
PY
)
    [ "$got" = ok ] || { echo "FAIL lib-bindable: $C's library: $got"; fail=1; }
done
if [ $fail = 0 ] && [ -x "$REF" ]; then
    cmp -s "$W/xcc/libBind.$EXT" "$W/$(basename "$XC")/libBind.$EXT" \
        || { echo "FAIL lib-bindable: the two libraries differ"; fail=1; }
fi
[ $fail = 0 ] && echo "lib-bindable: ok"
exit $fail
