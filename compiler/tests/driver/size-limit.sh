#!/bin/bash
# size-limit.sh — String, Data, Array, Map, Set, Bag and BinaryHeap stop the
# program when a length or capacity cannot be represented, instead of
# wrapping and writing past their buffer (#1906): "xcc: <what>: size too
# large" on the error stream and exit status 70, after whatever the program
# printed before. Each case forges a length or count at the class's limit
# (no gigabytes are allocated), then grows it by one more. A last case grows
# each class well past its first buffer and must still run to the end. Each
# target's leg runs where its runner is (the host, node for wasm32, the
# simulators for the 68000 and the 6502). wasm32 and the 68000 print the
# message with the program's output; the 6502 has no error stream, and
# there the status alone says it.
set -u
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
SIM65=bin/$XC_PLAT/xcc-sim-6502
SIM68=bin/$XC_PLAT/xcc-sim-68k
NODE=${NODE:-node}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT

# name, what it must name, what it prints first
cat > "$W/str.xc" <<'EOF'
#import "Foundation.xc"
#import "Stdio.xc"
i32 main(void)
{
    String* s = String.withCString("ab");
    s.append(String.withCString("cd"));
    Stdio.printf("%s\n", s.cString());
    s._length = String._maxLength();
    s.append(String.withCString("x"));
    Stdio.printf("not reached\n");
    return 0;
}
EOF
printf 'String.append\n' > "$W/str.what"; printf 'abcd\n' > "$W/str.out"

cat > "$W/data.xc" <<'EOF'
#import "Foundation.xc"
#import "Stdio.xc"
i32 main(void)
{
    u8 b[2];
    b[0] = (u8)1;
    b[1] = (u8)2;
    Data* d = Data.withCapacity(4);
    d.appendBytes(&b[0], 2);
    Stdio.printf("%d\n", (i32)d.length());
    d._length = Data._maxLength();
    d.appendBytes(&b[0], 1);
    Stdio.printf("not reached\n");
    return 0;
}
EOF
printf 'Data.appendBytes\n' > "$W/data.what"; printf '2\n' > "$W/data.out"

cat > "$W/arr.xc" <<'EOF'
#import "Foundation.xc"
#import "Stdio.xc"
i32 main(void)
{
    Array* a = new Array();
    a.add(String.withCString("a"));
    a.add(String.withCString("b"));
    Stdio.printf("%d\n", (i32)a.count());
    a._count = Array._maxCount();
    a._capacity = a._count;
    a.add(String.withCString("c"));
    Stdio.printf("not reached\n");
    return 0;
}
EOF
printf 'Array.add\n' > "$W/arr.what"; printf '2\n' > "$W/arr.out"

cat > "$W/map.xc" <<'EOF'
#import "Foundation.xc"
#import "Stdio.xc"
i32 main(void)
{
    Map* m = new Map();
    m.set(String.withCString("a"), String.withCString("1"));
    Stdio.printf("%d\n", (i32)m.count());
    m._capacity = Map._maxCapacity();
    m._count = m._capacity - m._capacity / 4;
    m.set(String.withCString("b"), String.withCString("2"));
    Stdio.printf("not reached\n");
    return 0;
}
EOF
printf 'Map.set\n' > "$W/map.what"; printf '1\n' > "$W/map.out"

cat > "$W/set.xc" <<'EOF'
#import "Foundation.xc"
#import "Stdio.xc"
i32 main(void)
{
    Set* s = new Set();
    s.add(String.withCString("a"));
    Stdio.printf("%d\n", (i32)s.count());
    s._capacity = Set._maxCapacity();
    s._count = s._capacity - s._capacity / 4;
    s.add(String.withCString("b"));
    Stdio.printf("not reached\n");
    return 0;
}
EOF
printf 'Set.add\n' > "$W/set.what"; printf '1\n' > "$W/set.out"

cat > "$W/bag.xc" <<'EOF'
#import "Foundation.xc"
#import "Stdio.xc"
i32 main(void)
{
    Bag* b = new Bag();
    b.add(String.withCString("a"));
    b.add(String.withCString("a"));
    Stdio.printf("%d\n", b.totalCount());
    b._capacity = Bag._maxCapacity();
    b._count = b._capacity - b._capacity / 4;
    b.add(String.withCString("b"));
    Stdio.printf("not reached\n");
    return 0;
}
EOF
printf 'Bag.add\n' > "$W/bag.what"; printf '2\n' > "$W/bag.out"

# The heap first grows past its first buffer, then is forged full at a count
# no target can hold.
cat > "$W/heap.xc" <<'EOF'
#import "Foundation.xc"
#import "Stdio.xc"
i32 main(void)
{
    BinaryHeap* h = new BinaryHeap();
    String* k = String.withCString("k");
    for (i32 i = 0; i < 40; i++)
        h.insert(k, 40 - i);
    Stdio.printf("%d %d\n", h.count(), h.minimumPriority());
    h._capacity = $FFFF_FFFF;
    h._count = h._capacity;
    h.insert(k, 0);
    Stdio.printf("not reached\n");
    return 0;
}
EOF
printf 'BinaryHeap.insert\n' > "$W/heap.what"; printf '40 1\n' > "$W/heap.out"

# Growth below the limits is unchanged: each class past its first buffers.
cat > "$W/grow.xc" <<'EOF'
#import "Foundation.xc"
#import "Stdio.xc"
i32 main(void)
{
    String* s = String.withCString("");
    Data* d = new Data();
    Array* a = new Array();
    Map* m = new Map();
    Set* t = new Set();
    for (i32 i = 0; i < 300; i++)
        {
        String* k = String.withFormat("k%d", i);
        s.append(k);
        d.appendByte((u8)i);
        a.add(k);
        m.set(k, k);
        t.add(k);
        }
    Stdio.printf("%d %d %d %d %d\n", (i32)s.byteLength(), (i32)d.length(), (i32)a.count(),
                 (i32)m.count(), (i32)t.count());
    return 0;
}
EOF
printf '1090 300 300 300 300\n' > "$W/grow.out"

fail=0
check() {   # name target got-out got-err rc compiler
    local name=$1 tgt=$2 out=$3 err=$4 rc=$5 c=$6 want_rc=70
    [ "$name" = grow ] && want_rc=0
    if [ "$rc" != $want_rc ]; then echo "FAIL $c $tgt $name: status $rc, want $want_rc"; fail=1; return; fi
    if ! cmp -s <(tr -d '\r' < "$out" | sed '/^$/d') "$W/$name.out"; then
        echo "FAIL $c $tgt $name: output"; diff "$W/$name.out" "$out" | sed 's/^/    /'; fail=1; return; fi
    if [ "$name" != grow ] && [ -n "$err" ]; then
        local want="xcc: $(cat "$W/$name.what"): size too large"
        if ! grep -qxF "$want" <(tr -d '\r' < "$err"); then
            echo "FAIL $c $tgt $name: want '$want', got:"; sed 's/^/    /' "$err"; fail=1; return; fi
    fi
    echo "PASS $c $tgt $name"
}

# A target whose diagnostics go out with the program's own output (wasm32
# and TOS send them through _putc, as Stdio.error does): the message is
# taken out of the stream, and must have been there.
inline() {  # name target all rc compiler
    local name=$1 tgt=$2 all=$3 rc=$4 c=$5
    local want="xcc: $(cat "$W/$name.what" 2>/dev/null): size too large"
    grep -vxF "$want" <(tr -d '\r' < "$all") > "$W/o"
    check $name "$tgt" "$W/o" "" $rc $c
    if [ "$name" != grow ] && ! grep -qxF "$want" <(tr -d '\r' < "$all"); then
        echo "FAIL $c $tgt $name: no message"; fail=1; fi
}

for c in bin/$XC_PLAT/xcc bin/$XC_PLAT/xcc-xc; do
    [ -x "$c" ] || continue
    n=$(basename "$c")
    for name in str data arr map set bag heap grow; do
        for O in 0 2; do
            # The host.
            host=arm64; [ "$XC_PLAT" = linux ] && host=x86_64
            if "$c" -q -O$O -A $host -H . -o "$W/$name" "$W/$name.xc" > "$W/e" 2>&1; then
                "$W/$name" > "$W/o" 2> "$W/x"; check $name "$host-O$O" "$W/o" "$W/x" $? $n
            else echo "FAIL $n $host $name: no build: $(head -c 300 "$W/e")"; fail=1; fi
            # wasm32 under node.
            if command -v "$NODE" > /dev/null 2>&1; then
                if "$c" -q -O$O -A wasm32 -H . -o "$W/$name" "$W/$name.xc" > "$W/e" 2>&1; then
                    "$NODE" "$W/$name.js" > "$W/all" 2>&1; inline $name "wasm32-O$O" "$W/all" $? $n
                else echo "FAIL $n wasm32 $name: no build: $(head -c 300 "$W/e")"; fail=1; fi
            fi
            # The 68000 under its simulator (GEMDOS Cconws is the console).
            if [ -x "$SIM68" ]; then
                if "$c" -q -O$O -A m68k -H . -o "$W/$name.prg" "$W/$name.xc" > "$W/e" 2>&1; then
                    "$ROOT/$SIM68" "$W/$name.prg" > "$W/all" 2>/dev/null; inline $name "m68k-O$O" "$W/all" $? $n
                else echo "FAIL $n m68k $name: no build: $(head -c 300 "$W/e")"; fail=1; fi
            fi
            # The 6502 under its simulator: the status alone.
            if [ -x "$SIM65" ]; then
                if "$c" -q -O$O -A 6502 -H . -o "$W/$name.xex" "$W/$name.xc" > "$W/e" 2>&1; then
                    ( cd "$W" && "$ROOT/$SIM65" -m xt -d "$W/$name.xex" < /dev/null > "$W/o" 2>/dev/null ); rc=$?
                    check $name "xt6502-O$O" "$W/o" "" $rc $n
                else echo "FAIL $n xt6502 $name: no build: $(head -c 300 "$W/e")"; fail=1; fi
            fi
        done
    done
done
exit $fail
