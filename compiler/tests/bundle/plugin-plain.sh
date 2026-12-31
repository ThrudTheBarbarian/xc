#!/bin/bash
# plugin-plain.sh — a by-protocol plugin is a plain build with its own runtime
# and standard library (plugin-abi.md §2, §3; #1860). Two plain plugins loaded
# in one host at once, both using par and SharedBuffer, do not clash; closing
# them stops their par lanes and session-queue workers, leaving no thread
# behind; opening the first again starts new lanes and works.
#
#     XC=bin/osx/xcc-xc bash tests/bundle/plugin-plain.sh
cd "$(dirname "$0")/../.." || exit 1
XC="${XC:-bin/osx/xcc-xc}"
case "$(uname -s)" in
    Darwin) EXT=dylib; OTHER="-A x86_64"; OEXT=so ;;
    *)      EXT=so;    OTHER="";         OEXT="" ;;
esac
L=$(mktemp -d /tmp/plugin-plain.XXXX)
trap 'rm -rf "$L"' EXIT
rc=0
check() { # name, expected text, command...
    local n="$1" want="$2"; shift 2
    "$@" > "$L/got" 2>&1
    if grep -q -- "$want" "$L/got"; then
        echo "PASS plugin-plain $n"
    else
        echo "FAIL plugin-plain $n (wanted '$want')"; sed 's/^/    /' "$L/got" | head -6; rc=1
    fi
}
export XCC_PLUGIN_STORE="$L/store"
"$XC" --bundle "$L/pa" --bundle-key "$L/key" --bundle-name pa -o "$L/pa.$EXT" tests/bundle/protopar.xc > /dev/null \
    || { echo "FAIL plugin-plain build a"; exit 1; }
"$XC" --bundle "$L/pb" --bundle-key "$L/key" --bundle-name pb -o "$L/pb.$EXT" tests/bundle/protopar.xc > /dev/null \
    || { echo "FAIL plugin-plain build b"; exit 1; }
"$XC" --par-style=cpu -q -H . -o "$L/host" tests/bundle/protoparhost.xc \
    || { echo "FAIL plugin-plain host build"; exit 1; }
if XC_PAR=cpu "$L/host" "$L/pa" "$L/pb" > "$L/out" 2>&1; then
    :
else
    echo "FAIL plugin-plain host run"; sed 's/^/    /' "$L/out" | head -10; exit 1
fi
check "plugin A runs par and SharedBuffer" "A scale 2: ok" cat "$L/out"
check "plugin B runs par and SharedBuffer" "B scale 3: ok" cat "$L/out"
check "the host's SIGSEGV handler is its own" "sigsegv handler same" cat "$L/out"
base=$(sed -n 's/^threads base //p' "$L/out" | head -1)
open=$(sed -n 's/^threads open //p' "$L/out" | head -1)
closed=$(sed -n 's/^threads closed //p' "$L/out" | head -1)
closed2=$(sed -n 's/^threads closed2 //p' "$L/out" | head -1)
sizes_ok=1
for v in "$base" "$open" "$closed" "$closed2"; do
    case "$v" in ''|*[!0-9]*) sizes_ok=0 ;; esac
done
if [ "$sizes_ok" = 1 ] && [ "$open" -gt "$base" ]; then
    echo "PASS plugin-plain both plugins' threads appear"
else
    echo "FAIL plugin-plain both plugins' threads appear (base='$base' open='$open')"; rc=1
fi
if [ "$sizes_ok" = 1 ] && [ "$closed" = "$base" ]; then
    echo "PASS plugin-plain closing both leaves no thread"
else
    echo "FAIL plugin-plain closing both leaves no thread (base='$base' closed='$closed')"; rc=1
fi
check "plugin A opens again and runs par" "A again scale 5: ok" cat "$L/out"
if [ "$sizes_ok" = 1 ] && [ "$closed2" = "$base" ]; then
    echo "PASS plugin-plain closing it again leaves no thread"
else
    echo "FAIL plugin-plain closing it again leaves no thread (base='$base' closed2='$closed2')"; rc=1
fi
check "the host's own par still runs" "host par: ok" cat "$L/out"
[ $rc = 0 ] && echo "--- plugin-plain: pass ---" || echo "--- plugin-plain: fail ---"
exit $rc
