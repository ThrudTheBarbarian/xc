#!/bin/bash
# class-lookup-scale.sh — Object.newInstanceOfClass(name) finds a class
# through a hash table, so the time per call does not grow with the number of
# classes (#2148).
#
# Two programs with the same lookups are built: one with 16 classes, one with
# 256. Each looks up every class it has (checking the class made is the one
# named), an unknown name and the empty name; then times a million unknown
# lookups and a hundred thousand lookups of its last class. The time per call
# in the larger program must stay within 4 times the smaller one's: a scan of
# every class would be about 16 times slower. Both are run 5 times and the
# least time kept, so a busy host does not fail the test.
#
#   bash tests/driver/class-lookup-scale.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0

gen() {  # <classes> <file>
    local n=$1 f=$2 i
    {
        echo '#import "Stdio.xc"'
        echo '#import "MonotonicClock.xc"'
        echo 'class Base { i32 tag(void) { return (i32)-1; } }'
        for ((i = 0; i < n; i++)); do
            echo "class K$i : Base { i32 tag(void) { return (i32)$i; } }"
        done
        cat <<'XC'
i32 ok(String* name, i32 want)
    {
    Object* o = Object.newInstanceOfClass(name);
    if (o == (Object*)0)
        return (i32)0;
    Base* b = (Base*)o;
    return b.tag() == want ? (i32)1 : (i32)0;
    }
i32 main(void)
    {
    i32 bad = (i32)0;
XC
        for ((i = 0; i < n; i++)); do
            echo "    if (ok(String.withCString(\"K$i\"), (i32)$i) == (i32)0) bad = bad + (i32)1;"
        done
        cat <<'XC'
    if (Object.newInstanceOfClass(String.withCString("NoSuch")) != (Object*)0) bad = bad + (i32)1;
    if (Object.newInstanceOfClass(String.withCString("")) != (Object*)0) bad = bad + (i32)1;
    if (Object.newInstanceOfClass((String*)0) != (Object*)0) bad = bad + (i32)1;
    if (ok(String.withCString("K"), (i32)0) != (i32)0) bad = bad + (i32)1;
    Stdio.printf("functional bad=%d\n", bad);
    String* miss = String.withCString("NoSuch");
    i64 t0 = MonotonicClock.monotonicNanos();
    i32 s = (i32)0;
    for (i32 i = (i32)0; i < (i32)1000000; i = i + (i32)1)
        if (Object.newInstanceOfClass(miss) != (Object*)0) s = s + (i32)1;
    i64 t1 = MonotonicClock.monotonicNanos();
XC
        echo "    String* last = String.withCString(\"K$((n - 1))\");"
        cat <<'XC'
    for (i32 i = (i32)0; i < (i32)100000; i = i + (i32)1)
        if (Object.newInstanceOfClass(last) != (Object*)0) s = s + (i32)1;
    i64 t2 = MonotonicClock.monotonicNanos();
    Stdio.printf("miss %ld hit %ld s=%d\n", (t1 - t0) / (i64)1000000, (t2 - t1) / (i64)100000, s);
    return 0;
    }
XC
    } > "$f"
}

timed() {  # <program> <label> -> prints the least miss and hit ns/call
    local prog=$1 label=$2 r line miss hit bestm= hitb=
    for r in 1 2 3 4 5; do
        line=$("$prog" 2>&1) || { echo "FAIL class-lookup-scale: $label did not run" >&2; return 1; }
        case "$line" in
            *"functional bad=0"*) ;;
            *) echo "FAIL class-lookup-scale: $label: $(echo "$line" | head -1)" >&2; return 1 ;;
        esac
        miss=$(echo "$line" | awk '/^miss /{print $2}')
        hit=$(echo "$line" | awk '/^miss /{print $4}')
        [ -n "$miss" ] && [ -n "$hit" ] || { echo "FAIL class-lookup-scale: $label: no timing: $line" >&2; return 1; }
        if [ -z "$bestm" ] || [ "$miss" -lt "$bestm" ]; then bestm=$miss; fi
        if [ -z "$hitb" ] || [ "$hit" -lt "$hitb" ]; then hitb=$hit; fi
    done
    echo "$bestm $hitb"
}

for n in 16 256; do
    gen "$n" "$W/c$n.xc"
    "$XC" -q -O2 -H . -o "$W/c$n" "$W/c$n.xc" > "$W/c$n.log" 2>&1 \
        || { echo "FAIL class-lookup-scale: $n classes did not build"; head -5 "$W/c$n.log"; exit 1; }
done

small=$(timed "$W/c16" "16 classes") || exit 1
large=$(timed "$W/c256" "256 classes") || exit 1
sm=$(echo "$small" | awk '{print $1}'); sh=$(echo "$small" | awk '{print $2}')
lm=$(echo "$large" | awk '{print $1}'); lh=$(echo "$large" | awk '{print $2}')
echo "class-lookup-scale: 16 classes: miss ${sm} ns hit ${sh} ns; 256 classes: miss ${lm} ns hit ${lh} ns"
awk -v a="$sm" -v b="$lm" 'BEGIN { exit !(b <= 4 * a + 2) }' \
    || { echo "FAIL class-lookup-scale: unknown-name lookup grew from ${sm} to ${lm} ns per call"; fail=1; }
awk -v a="$sh" -v b="$lh" 'BEGIN { exit !(b <= 4 * a + 2) }' \
    || { echo "FAIL class-lookup-scale: known-class lookup grew from ${sh} to ${lh} ns per call"; fail=1; }
[ $fail = 0 ] && echo "class-lookup-scale: ok"
exit $fail
