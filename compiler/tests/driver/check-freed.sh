#!/bin/bash
# check-freed.sh — -fcheck-freed (#2000): a test build that keeps what it
# frees, marked, and checks every use of an object against it.
#
#   borrowed.xc  a borrowed parameter whose object a store frees before its
#                next use: built with -fcheck-freed it stops with exit 70 and
#                "use of a freed Obj", naming where it was used and the
#                release that freed it
#   fine.xc      no such use: built with -fcheck-freed it runs to the end
#   m68k         a target without the runtime support is refused, by name
#
# On arm64 macOS and x86-64 Linux, with xcc-xc (XC= for another driver).
#
#   bash tests/driver/check-freed.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) PLAT=osx ;;
    Linux-x86_64) PLAT=linux ;;
    *) echo "--- check-freed: skipped (host) ---"; exit 0 ;;
esac
XC=${XC:-bin/$PLAT/xcc-xc}
D=tests/driver/check-freed
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
bad() { echo "  FAIL: $*"; fail=1; }

if "$XC" -q -O2 -H . -fcheck-freed -o "$W/borrowed" $D/borrowed.xc > "$W/b" 2>&1; then
    perl -e 'alarm 60; exec @ARGV' "$W/borrowed" > "$W/out" 2>&1; rc=$?
    [ $rc = 70 ] || bad "borrowed: exit $rc, want 70: $(head -2 "$W/out")"
    grep -q "borrowed.xc:7:[0-9]*: use of a freed Obj (freed by the release at borrowed.xc:8)" "$W/out" \
        || bad "borrowed: wrong message: $(head -2 "$W/out")"
else
    bad "borrowed does not build: $(head -3 "$W/b")"
fi
if "$XC" -q -O2 -H . -fcheck-freed -o "$W/fine" $D/fine.xc > "$W/b" 2>&1; then
    got=$(perl -e 'alarm 60; exec @ARGV' "$W/fine" 2>&1); rc=$?
    [ $rc = 0 ] && [ "$got" = "sum 500500" ] || bad "fine: exit $rc, '$got', want 'sum 500500'"
else
    bad "fine does not build: $(head -3 "$W/b")"
fi
if "$XC" -q -A m68k -H . -fcheck-freed -o "$W/st.prg" $D/fine.xc > "$W/b" 2>&1; then
    bad "m68k: -fcheck-freed was accepted"
else
    grep -q "fcheck-freed is implemented for arm64, x86_64 and win64 so far" "$W/b" || bad "m68k: $(head -2 "$W/b")"
fi
echo "--- check-freed: $([ $fail = 0 ] && echo pass || echo FAIL) ---"
exit $fail
