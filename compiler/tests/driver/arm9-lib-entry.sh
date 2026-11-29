#!/bin/bash
# arm9-lib-entry.sh — an arm9 library carries no program entry. The runtime's
# `main` (rtmain-arm9.s: record argc/argv, call the program's xt_main) is
# linked into a program only. In a library it made the library import
# xt_main, which the XTOS loader cannot resolve: it loads a program's
# libraries before the program, so the load failed with "undefined symbol".
# A program still has its `main`. Both compilers, the same images.
#     bash tests/driver/arm9-lib-entry.sh
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
cd "$(dirname "$0")/../.."
SR="${XTC_ARM9_SYSROOT:-}"
[ -n "$SR" ] && [ -d "$SR" ] || { echo "SKIP arm9-lib-entry: no arm9 sysroot (XTC_ARM9_SYSROOT)"; exit 0; }
W=$(mktemp -d /tmp/arm9-entry.XXXX)
trap 'rm -rf "$W"' EXIT
rc=0
for c in xcc xcc-xc; do
    B=bin/osx/$c; [ -x "$B" ] || B=bin/linux/$c; [ -x "$B" ] || continue
    "$B" -q -H . -A arm9 -L "$SR" --emit-lib -o "$W/$c.lib.so" tests/crossmod/blib.xc 2>/dev/null || { echo "FAIL arm9-lib-entry: $c cannot build the library"; rc=1; continue; }
    "$B" -q -H . -A arm9 -L "$SR" -o "$W/$c.prog.so" tests/fixtures/for_in_inferred_type.xc 2>/dev/null || { echo "FAIL arm9-lib-entry: $c cannot build the program"; rc=1; continue; }
    # The dynamic string table names every imported and exported symbol.
    LC_ALL=C grep -aq 'xt_main' "$W/$c.lib.so" && { echo "FAIL arm9-lib-entry: $c: the library imports xt_main"; rc=1; }
    LC_ALL=C grep -aq 'xt_main' "$W/$c.prog.so" || { echo "FAIL arm9-lib-entry: $c: the program has no entry glue"; rc=1; }
done
if [ -f "$W/xcc.prog.so" ] && [ -f "$W/xcc-xc.prog.so" ]; then
    cmp -s "$W/xcc.prog.so" "$W/xcc-xc.prog.so" || { echo "FAIL arm9-lib-entry: the two compilers' programs differ"; rc=1; }
fi
[ $rc = 0 ] && echo "arm9-lib-entry: ok"
exit $rc
