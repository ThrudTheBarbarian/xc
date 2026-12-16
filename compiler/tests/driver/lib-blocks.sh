#!/bin/bash
# lib-blocks.sh — block types cross a library's interface (#1622).
#
# A block type is a pointer to its signature's base class (`Blk$u32$u32*`),
# which each unit that spells the signature makes for itself. A library's
# interface wrote that name for a block parameter, result or field, and a
# client that never spelled the signature had no class for it: "unsupported:
# type Blk$void$…". The interface now carries the signatures its types name,
# and the client makes their base classes as if it had spelled them.
#
# The library takes and returns blocks (methods and a free function), keeps
# one in a field and two in an array field, and takes a block that takes a
# block. One client passes literals; the other never names a block type: it
# takes blocks with `auto`, from a free function and from a method (#1625),
# and hands blocks back to the library. Every pair of compilers in this
# tree, as library and client, on this machine; on wasm32 too where node is
# installed.
#
#   bash tests/driver/lib-blocks.sh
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
cat > "$W/Blocks.xc" <<'XC'
#import "Foundation.xc"
class Pipe : Object
{
    block _kept void(Pipe*, String*);
    block _steps[2] u32(u32);
    String* name;
    void init(void) { name = String.withCString("pipe"); }
    u32 apply(block cb u32(u32), u32 n) { return cb(n); }
    block a u32(u32) adder(u32 base) { block add u32(u32 n) = { return base + n; } return add; }
    void keep(block cb void(Pipe*, String*)) { _kept = cb; }
    void fire(String* s) { if (_kept != 0) _kept(self, s); }
    void setSteps(block f u32(u32), block g u32(u32)) { _steps[0] = f; _steps[1] = g; }
    u32 run(u32 n) { return _steps[1](_steps[0](n)); }
    u32 each(block visit u32(block u32(u32)), u32 n) { block inc u32(u32 v) = { return v + n; } return visit(inc); }
}
block d u32(u32) doubler(void) { block twice u32(u32 v) = { return v * 2; } return twice; }
XC
cat > "$W/literals.xc" <<'XC'
#import "Stdio.xc"
#import <Blocks>
i32 main(void)
{
    Pipe* p = new Pipe();
    u32 base = 10;
    Stdio.printf("apply %u\n", p.apply(block u32(u32 v) { return v * 2 + base; }, 5));
    p.keep(block void(Pipe* q, String* s) { Stdio.printf("kept %s %s\n", q.name.cString(), s.cString()); });
    p.fire(String.withCString("fired"));
    p.setSteps(block u32(u32 v) { return v + 1; }, block u32(u32 v) { return v * 3; });
    Stdio.printf("run %u\n", p.run(4));
    Stdio.printf("each %u\n", p.each(block u32(block f u32(u32)) { return f(100); }, 7));
    block a u32(u32) = p.adder(7);
    Stdio.printf("adder %u\n", a(1));
    return 0;
}
XC
cat > "$W/plain.xc" <<'XC'
#import "Stdio.xc"
#import <Blocks>
i32 main(void)
{
    Pipe* p = new Pipe();
    auto d = doubler();
    Stdio.printf("doubler %u\n", d(21));
    Stdio.printf("apply %u\n", p.apply(d, 2));
    p.setSteps(d, p.adder(1));
    Stdio.printf("run %u\n", p.run(3));
    auto a = p.adder(7);
    Stdio.printf("adder %u\n", a(1));
    p.fire(String.withCString("nothing kept"));
    return 0;
}
XC
want_literals='apply 20
kept pipe fired
run 15
each 107
adder 8'
want_plain='doubler 42
apply 4
run 7
adder 8'
fail=0
# check NAME WANT GOT
check() {
    [ "$3" = "$2" ] || { echo "FAIL lib-blocks: $1:"; echo "$3" | sed 's/^/    /'; fail=1; }
}
for lc in "$REF" "$XC"; do
    L=$(basename "$lc")
    mkdir -p "$W/$L"
    ( cd "$W" && "$lc" -q -O2 -H "$H" --emit-lib -o "$W/$L/libBlocks.$EXT" Blocks.xc ) > "$W/err" 2>&1 \
        || { echo "FAIL lib-blocks: $L does not build the library: $(head -c 300 "$W/err")"; fail=1; continue; }
    for cc in "$REF" "$XC"; do
        C=$(basename "$cc")
        for m in literals plain; do
            ( cd "$W" && "$cc" -q -O2 -H "$H" -L "$W/$L" -o "$W/$L/$m-$C" $m.xc ) > "$W/err" 2>&1 \
                || { echo "FAIL lib-blocks: $C does not build $m.xc against $L's library: $(head -c 300 "$W/err")"; fail=1; continue; }
            w=want_$m
            check "$L library, $C client, $m.xc" "${!w}" "$("$W/$L/$m-$C" 2>&1)"
        done
    done
done
# wasm32: a library module and an app module, run by node.
if command -v node > /dev/null; then
    for X in "$REF" "$XC"; do
        n=$(basename "$X"); D="$W/wasm-$n"; mkdir -p "$D"
        cp "$W"/*.xc "$D/"
        ( cd "$D" && "$X" -q -O2 -A wasm32 -H "$H" --emit-lib -o libBlocks Blocks.xc ) > "$D/err" 2>&1 \
            || { echo "FAIL lib-blocks: $n does not build the wasm32 library: $(head -c 300 "$D/err")"; fail=1; continue; }
        for m in literals plain; do
            ( cd "$D" && "$X" -q -O2 -A wasm32 -H "$H" -L . -o $m $m.xc ) > "$D/err" 2>&1 \
                || { echo "FAIL lib-blocks: $n does not build $m.xc for wasm32: $(head -c 300 "$D/err")"; fail=1; continue; }
            w=want_$m
            check "wasm32, $n, $m.xc" "${!w}" "$(cd "$D" && node $m.js 2>&1)"
        done
    done
else
    echo "lib-blocks: wasm32 skipped (no node)"
fi
[ $fail = 0 ] && echo "lib-blocks: ok"
exit $fail
