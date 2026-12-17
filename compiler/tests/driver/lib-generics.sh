#!/bin/bash
# lib-generics.sh — generic arguments cross a library's interface (#1666).
#
# A typed collection is erased (`Array<Item>*` is an `Array*`), and a
# library's interface spells a method's parameters that way. The analysers
# compare signatures with the arguments erased, but the lowering filled a
# protocol's row by comparing spellings, so a client class implementing an
# OPTIONAL method that takes `Array<Item>*` passed the conformance check and
# kept a null entry: the library saw the method as missing, with no message.
#
# The library declares a protocol with a required method and optional ones
# that take and return typed collections (one nested), a class whose
# overridable method takes one, and a host that calls the optional methods
# only where the kind has them. The client implements them all and overrides
# the class method. A second client declares a method with an optional
# requirement's name whose parameters match no declaration of it, which is
# now an error. Every pair of compilers in this tree, as library and client.
#
#   bash tests/driver/lib-generics.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
H=$(pwd)
REF=${REF:-bin/$PLAT/xcc}
XC=${XC:-bin/$PLAT/xcc-xc}
case "$REF" in /*) ;; *) REF="$H/$REF" ;; esac
case "$XC" in /*) ;; *) XC="$H/$XC" ;; esac
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/Kinds.xc" <<'XC'
#import "Foundation.xc"
class Item : Object
{
    i32 v;
}
protocol Kind
{
    i32 base(void);
    optional i32 place(Item* first, Array<Item>* rest, i32 width);
    optional Array<String>* names(Data* src);
    optional i32 deep(Array<Array<Item>>* rows);
    optional i32 untouched(Array<Item>* xs);
}
class Counter : Object
{
    i32 count(Array<Item>* xs) { return (i32)xs.count(); }
}
class Host : Object
{
    static i32 run(Kind* k, Counter* c)
    {
        Item* a = new Item(); a.v = 3;
        Item* b = new Item(); b.v = 4;
        Array<Item>* xs = new Array();
        xs.add(a); xs.add(b);
        Array<Array<Item>>* rows = new Array();
        rows.add(xs); rows.add(xs);
        i32 r = k.base();
        callback pl i32(Item* first, Array<Item>* rest, i32 width) = &k.place;
        callback nm Array<String>*(Data* src) = &k.names;
        callback dp i32(Array<Array<Item>>* rows) = &k.deep;
        callback un i32(Array<Item>* xs) = &k.untouched;
        if (pl) r = r + pl(a, xs, (i32)100);
        if (nm) r = r + (i32)nm(Data.withString(String.withCString("x"))).count() * 1000;
        if (dp) r = r + dp(rows) * 10000;
        if (un) r = r - 1;
        return r + c.count(xs) * 100000;
    }
}
XC
cat > "$W/client.xc" <<'XC'
#import "Stdio.xc"
#import <Kinds>
class Box : Object<Kind>
{
    i32 base(void) { return 1; }
    i32 place(Item* first, Array<Item>* rest, i32 width) { return width + first.v * 10 + ((Item*)rest.get(1)).v; }
    Array<String>* names(Data* src) { Array<String>* n = new Array(); n.add(String.withCString("a")); n.add(String.withCString("b")); return n; }
    i32 deep(Array<Array<Item>>* rows) { return (i32)rows.count(); }
}
class Triple : Counter
{
    i32 count(Array<Item>* xs) { return (i32)xs.count() * 3; }
}
i32 main(void)
{
    Stdio.printf("run %d\n", Host.run((Kind*)new Box(), new Triple()));
    return 0;
}
XC
cat > "$W/wrong.xc" <<'XC'
#import "Stdio.xc"
#import <Kinds>
class Box : Object<Kind>
{
    i32 base(void) { return 1; }
    i32 place(String* first, Array<Item>* rest, i32 width) { return width; }
}
i32 main(void)
{
    Stdio.printf("run %d\n", Host.run((Kind*)new Box(), new Counter()));
    return 0;
}
XC
want='run 622135'
fail=0
for lc in "$REF" "$XC"; do
    L=$(basename "$lc")
    mkdir -p "$W/$L"
    ( cd "$W" && "$lc" -q -O2 -H "$H" --emit-lib -o "$W/$L/libKinds.$EXT" Kinds.xc ) > "$W/err" 2>&1 \
        || { echo "FAIL lib-generics: $L does not build the library: $(head -c 300 "$W/err")"; fail=1; continue; }
    for cc in "$REF" "$XC"; do
        C=$(basename "$cc")
        if ( cd "$W" && "$cc" -q -O2 -H "$H" -L "$W/$L" -o "$W/$L/client-$C" client.xc ) > "$W/err" 2>&1; then
            got=$("$W/$L/client-$C" 2>&1)
            [ "$got" = "$want" ] || { echo "FAIL lib-generics: $L library, $C client: $got (want $want)"; fail=1; }
        else
            echo "FAIL lib-generics: $C does not build client.xc against $L's library: $(head -c 300 "$W/err")"; fail=1
        fi
        if ( cd "$W" && "$cc" -q -O2 -H "$H" -L "$W/$L" -o "$W/$L/wrong-$C" wrong.xc ) > "$W/err" 2>&1; then
            echo "FAIL lib-generics: $C builds wrong.xc against $L's library (an optional method's signature matches no declaration)"; fail=1
        elif ! grep -q "place" "$W/err"; then
            echo "FAIL lib-generics: $C refuses wrong.xc without naming 'place': $(head -c 300 "$W/err")"; fail=1
        fi
    done
done
[ $fail = 0 ] && echo "PASS lib-generics"
exit $fail
