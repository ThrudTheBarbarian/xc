#!/bin/bash
# c-odd-width-stores.sh — a C store to an integer whose store size is 3, 5,
# 6 or 7 bytes (clang's i17-i24, i33-i56, from packed bitfields) writes
# exactly that many bytes, and the load reads only them (#2062). The
# neighbouring bytes, in the struct and in the next global, must come
# through unchanged; the values are clang's.
#
#   bash tests/driver/c-odd-width-stores.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-odd-width-stores: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
clang -O0 -w -o "$W/ref" tests/c/odd_width_stores.c || { echo "FAIL c-odd-width-stores: clang does not build it"; exit 1; }
want=$("$W/ref")
case "$want" in *"guards ok"*) ;; *) echo "FAIL c-odd-width-stores: clang's build printed '$want'"; exit 1 ;; esac
for O in 0 2 3; do
    "$XC" -q -O$O -o "$W/a$O" tests/c/odd_width_stores.c > "$W/err" 2>&1 \
        || { echo "FAIL c-odd-width-stores: does not build at -O$O"; grep -i error "$W/err"; exit 1; }
    got=$("$W/a$O" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL c-odd-width-stores -O$O: printed '$got', want '$want'"; exit 1; }
done
echo "c-odd-width-stores: ok"
