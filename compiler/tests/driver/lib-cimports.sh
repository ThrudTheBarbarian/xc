#!/bin/bash
# lib-cimports.sh — a client re-reads the C library an imported xc library's
# types come from. bmlib (tests/crossmod) exposes libGEM's OBJECT; its
# interface records `cImports: ["GEM"]`, and the client, which does not
# #import <GEM>, reads OBJECT from libGEM.so through the same DWARF reader —
# a reference, not a copy. The self-hosted compiler wrote cImports but never
# read them, so it refused the client ("Undefined identifier 'OBJECT'").
# Both compilers build the same client, and say the same when libGEM.so is
# not on the library search path. arm9, so it needs the loader's sysroot.
#     bash tests/driver/lib-cimports.sh
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
cd "$(dirname "$0")/../.."
SR="${XTC_ARM9_SYSROOT:-}"
[ -n "$SR" ] && [ -f "$SR/libGEM.so" ] || { echo "SKIP lib-cimports: no arm9 sysroot with libGEM.so (XTC_ARM9_SYSROOT)"; exit 0; }
W=$(mktemp -d /tmp/lib-cimports.XXXX)
trap 'rm -rf "$W"' EXIT
rc=0
mkdir -p "$W/nogem"
for f in "$SR"/*.so; do [ "$(basename "$f")" = libGEM.so ] || ln -s "$f" "$W/nogem/"; done
for c in xcc xcc-xc; do
    B=bin/osx/$c; [ -x "$B" ] || B=bin/linux/$c; [ -x "$B" ] || continue
    mkdir -p "$W/$c"
    "$B" -q -H . -A arm9 -L "$SR" --emit-lib -o "$W/$c/libbmlib.so" tests/crossmod/bmlib.xc 2>/dev/null \
        || { echo "FAIL lib-cimports: $c cannot build libbmlib.so"; rc=1; continue; }
    "$B" -q -H . -A arm9 -L "$SR" -L "$W/$c" -o "$W/$c/client.so" tests/crossmod/client.xc > "$W/$c.out" 2>&1 \
        || { echo "FAIL lib-cimports: $c cannot build the client:"; grep -v 'BSP not found' "$W/$c.out" | head -3; rc=1; continue; }
    "$B" -q -H . -A arm9 -L "$W/nogem" -L "$W/$c" -o "$W/$c/x.so" tests/crossmod/client.xc 2>&1 \
        | grep -v 'BSP not found' > "$W/$c.err"
    grep -q "needs C library 'GEM'" "$W/$c.err" || { echo "FAIL lib-cimports: $c does not say libGEM.so is missing"; rc=1; }
done
if [ -f "$W/xcc/client.so" ] && [ -f "$W/xcc-xc/client.so" ]; then
    cmp -s "$W/xcc/client.so" "$W/xcc-xc/client.so" || { echo "FAIL lib-cimports: the two compilers' clients differ"; rc=1; }
    cmp -s "$W/xcc.err" "$W/xcc-xc.err" || { echo "FAIL lib-cimports: the two compilers' missing-library errors differ"; rc=1; }
fi
[ $rc = 0 ] && echo "lib-cimports: ok"
exit $rc
