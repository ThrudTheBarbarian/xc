#!/bin/bash
# array-limits.sh — array sizes past 32 bits are errors (#293). A count of
# 2^32 wrapped to 0, and an array of more than 4 GB was given storage of its
# size mod 2^32 while .length kept the count, so writes ran off the end.
# Both compilers refuse a count past 32 bits and a global, local or field
# array past 4 GB with a message that says to allocate it with new T[n]
# (#321), and still build a 4 GB - 1 byte array. On x86-64 Linux a
# zero-filled global may pass 4 GB (#646; tests/driver/large-data.sh runs
# one), while a local, a field or an initialised global that large is still
# refused there.
#
#   bash tests/driver/array-limits.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REF=bin/$PLAT/xcc; XC=${XC:-bin/$PLAT/xcc-xc}
fail=0
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
printf '#import "Stdio.xc"\nu8 g[4294967296];\ni32 main(void) { return 0; }\n' > "$W/count.xc"
printf '#import "Stdio.xc"\ndouble a[600000000];\ni32 main(void) { a[1] = 1.0d; return 0; }\n' > "$W/global.xc"
printf '#import "Stdio.xc"\ni32 main(void) { double loc[700000000]; loc[3] = 1.0d; Stdio.printf("%%f\\n", loc[3]); return 0; }\n' > "$W/local.xc"
printf '#import "Stdio.xc"\nclass Big : Object { double v[600000000]; }\ni32 main(void) { return 0; }\n' > "$W/field.xc"
printf '#import "Stdio.xc"\nu8 a[4294967295];\ni32 main(void) { a[5] = (u8)1; return 0; }\n' > "$W/edge.xc"
printf '#import "Stdio.xc"\nu64 a[600000000] = { 1, 2 };\ni32 main(void) { return (i32)a[1]; }\n' > "$W/init.xc"
for c in "$REF" "$XC"; do
    [ -x "$c" ] || continue
    n=$(basename "$c")
    for f in count:"elements is past 4 GB; allocate it with new T\[n\]" global:"bytes, past 4 GB; allocate it with new T\[n\]" local:"bytes, past 4 GB; allocate it with new T\[n\]" field:"bytes, past 4 GB; allocate it with new T\[n\]"; do
        src=${f%%:*}; want=${f#*:}
        # For arm64 macOS, which refuses all four, whatever this host is: on an
        # x86-64 Linux host the default target builds the global (#646).
        if "$c" -q -H . -A arm64 -S -o "$W/o.s" "$W/$src.xc" > "$W/e" 2>&1; then
            echo "FAIL $n: the $src case built"; fail=1
        elif ! grep -q "$want" "$W/e"; then
            echo "FAIL $n: the $src case refused without '$want': $(head -c 200 "$W/e")"; fail=1
        fi
    done
    "$c" -q -H . -S -o "$W/o.s" "$W/edge.xc" > "$W/e" 2>&1 || { echo "FAIL $n: a 4 GB - 1 byte array refused: $(head -c 200 "$W/e")"; fail=1; }
    # x86-64 Linux: the zero-filled global builds; the others are refused.
    "$c" -q -H . -A x86_64 -S -o "$W/o.s" "$W/global.xc" > "$W/e" 2>&1 || { echo "FAIL $n: x86-64 Linux refused a zero-filled 4.8 GB global: $(head -c 200 "$W/e")"; fail=1; }
    for src in local field init; do
        if "$c" -q -H . -A x86_64 -S -o "$W/o.s" "$W/$src.xc" > "$W/e" 2>&1; then
            echo "FAIL $n: the $src case built for x86-64 Linux"; fail=1
        elif ! grep -q "bytes, past 4 GB; allocate it with new T\[n\]" "$W/e"; then
            echo "FAIL $n: the $src case refused for x86-64 Linux without the 4 GB message: $(head -c 200 "$W/e")"; fail=1
        fi
    done
done
[ $fail = 0 ] && echo "array-limits: ok"
exit $fail
