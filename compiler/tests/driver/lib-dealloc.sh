#!/bin/bash
# lib-dealloc.sh — a library's destructors are referenced, not copied (#1707).
#
# A class that owns a strong ivar gets a generated destructor. A library
# exports it, and its interface now says the library defines it, so a client
# references that one and generates no copy of its own. A written destructor
# was already referenced.
#
# The library has a class whose only ivar is strong (generated destructor),
# one with a written destructor, and one subclass of the first with nothing of
# its own (generated, for its ancestor's). The client uses all three and
# subclasses the first with another strong ivar. Expected: the same output,
# and no local `$dealloc` in the client for any library class: only the
# client's own subclass defines one. Every pair of compilers in this tree, as
# library and client.
#
#   bash tests/driver/lib-dealloc.sh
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
cat > "$W/Boxes.xc" <<'XC'
#import "Foundation.xc"
class Item : Object
{
    i32 v;
    void dealloc(void) { Stdio.printf("item %d gone\n", v); }
}
class Box : Object
{
    Item* item;
    void put(Item* i) { item = i; }
    i32 get(void) { return item == nil ? -1 : item.v; }
}
class Crate : Box
{
}
class Shelf : Object
{
    i32 n;
    void dealloc(void) { Stdio.printf("shelf %d gone\n", n); }
}
XC
cat > "$W/client.xc" <<'XC'
#import "Stdio.xc"
#import <Boxes>
class BigBox : Box
{
    Item* extra;
}
void fill(void)
{
    Item* a = new Item(); a.v = 1;
    Item* b = new Item(); b.v = 2;
    Item* c = new Item(); c.v = 3;
    BigBox* bb = new BigBox(); bb.put(a); bb.extra = b;
    Crate* cr = new Crate(); cr.put(c);
    Shelf* s = new Shelf(); s.n = 4;
    Stdio.printf("%d %d %d\n", bb.get(), bb.extra.v, cr.get());
}
i32 main(void)
{
    fill();
    Stdio.printf("done\n");
    return 0;
}
XC
fail=0
for lc in "$REF" "$XC"; do
    L=$(basename "$lc")
    mkdir -p "$W/$L"
    ( cd "$W" && "$lc" -q -O2 -H "$H" --emit-lib -o "$W/$L/libBoxes.$EXT" Boxes.xc ) > "$W/err" 2>&1 \
        || { echo "FAIL lib-dealloc: $L does not build the library: $(head -c 300 "$W/err")"; fail=1; continue; }
    for cc in "$REF" "$XC"; do
        C=$(basename "$cc")
        if ( cd "$W" && "$cc" -q -O2 -H "$H" -L "$W/$L" -o "$W/$L/client-$C" client.xc ) > "$W/err" 2>&1; then
            got=$(cd "$W/$L" && DYLD_LIBRARY_PATH="$W/$L" LD_LIBRARY_PATH="$W/$L" "./client-$C" 2>&1)
            # Each line once, in any order: the frees at the end of fill() run
            # in an order neither the test nor the fix decides.
            for line in "1 2 3" "item 1 gone" "item 2 gone" "item 3 gone" "shelf 4 gone" "done"; do
                [ "$(printf '%s\n' "$got" | grep -cx "$line")" = 1 ] \
                    || { echo "FAIL lib-dealloc: $L library, $C client: '$line' not printed once: $(printf '%s' "$got" | tr '\n' '|')"; fail=1; }
            done
            locals=$(nm "$W/$L/client-$C" | awk '$2 == "t" || $2 == "T" { print $3 }' \
                     | grep -E '^_?(Item|Box|Crate|Shelf)\$dealloc$')
            [ -z "$locals" ] || { echo "FAIL lib-dealloc: $L library, $C client defines its own:" $locals; fail=1; }
            nm "$W/$L/client-$C" | grep -qE ' [tT] _?BigBox\$dealloc$' \
                || { echo "FAIL lib-dealloc: $L library, $C client: no BigBox\$dealloc of its own"; fail=1; }
        else
            echo "FAIL lib-dealloc: $C does not build client.xc against $L's library: $(head -c 300 "$W/err")"; fail=1
        fi
    done
done
[ $fail = 0 ] && echo "PASS lib-dealloc"
exit $fail
