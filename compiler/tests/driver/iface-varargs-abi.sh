#!/bin/bash
# iface-varargs-abi.sh — a library built before xc variadics took their tail
# through a pointer to the caller's pack area (#1315) is refused, not linked.
# Its variadic functions and methods read their arguments the old way, so a
# client built now would pass them where they are not read. The interface
# format is v3 since; a library whose interface says v2 is refused by both
# compilers when a client imports it, with a message that says to rebuild it.
#
#   bash tests/driver/iface-varargs-abi.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REF=${REF:-bin/$PLAT/xcc}
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
cat > "$W/Sayer.xc" <<'XC'
#import "Stdio.xc"
class Sayer { void say(string fmt, ...) { Stdio.printf(fmt, ...); } }
XC
cat > "$W/use.xc" <<'XC'
#import "Stdio.xc"
#import <Sayer>
i32 main(void)
{
    Sayer* l = new Sayer();
    l.say("%d %d\n", 1, 2);
    return 0;
}
XC
for c in "$REF" "$XC"; do
    [ -x "$c" ] || continue
    n=$(basename "$c"); d="$W/lib-$n"; mkdir -p "$d"
    "$c" -q -A arm64-linux --emit-lib -o "$d/libSayer.so" "$W/Sayer.xc" > "$W/e" 2>&1 \
        || { echo "FAIL iface-varargs-abi: $n does not build the library: $(head -c 200 "$W/e")"; fail=1; continue; }
    grep -aq '"ifaceVersion":3' "$d/libSayer.so" \
        || { echo "FAIL iface-varargs-abi: no \"ifaceVersion\":3 in $n's library"; fail=1; continue; }
    # The library as an earlier xcc wrote it: interface format v2.
    LC_ALL=C perl -pi -e 's/"ifaceVersion":3/"ifaceVersion":2/g' "$d/libSayer.so"
    if "$c" -q -A arm64-linux -L "$d" -o "$W/use" "$W/use.xc" > "$W/e" 2>&1; then
        echo "FAIL iface-varargs-abi: $n built a client against a v2 interface"; fail=1
    elif ! grep -q "carries interface format v2, from an xcc that passed variadic arguments the old way" "$W/e"; then
        echo "FAIL iface-varargs-abi: $n refused it, but not for its variadic convention: $(head -c 300 "$W/e")"; fail=1
    else
        echo "ok: $n refuses the v2 library"
    fi
done
[ $fail -eq 0 ] && echo "iface-varargs-abi: ok"
exit $fail
