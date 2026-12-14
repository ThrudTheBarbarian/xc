#!/bin/bash
# class-table-mismatch.sh — a link refuses two differing copies of a class
# table (#1559). Each xc object carries the classes it uses, and a link keeps
# the first copy of a name defined from one source in several objects; that
# is sound only when the copies are the same. A stale object is the plain way
# to get two that are not: b.o compiled, then a method added at the end of
# Shape.xc, then a.o compiled. Linked silently before, code from one object called through
# the other's slots (#1555's shape). For each target: the stale pair must fail
# to link, naming a class table; the pair built from one Shape.xc must link
# (and, on this machine's own target, run).
#
#   bash tests/driver/class-table-mismatch.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/Shape1.xc" <<'XC'
#import "Foundation.xc"
class Shape
    {
    i32 _n;
    void init(void) { _n = 1; }
    i32 area(void) { return _n * 10; }
    i32 sides(void) { return _n * 4; }
    i32 colour(void) { return _n * 7; }
    }
XC
# Shape as edited after b.o was built: a method added at the end, so every
# method that both objects define keeps its place (and its origin, #663), and
# only the class's table differs: a.o's has a slot b.o's lacks.
sed 's/    i32 colour(void) { return _n \* 7; }/&\n    i32 depth(void) { return _n * 2; }/' "$W/Shape1.xc" > "$W/Shape2.xc"
cat > "$W/a.xc" <<'XC'
#import "Stdio.xc"
#import "Shape.xc"
i32 other(Shape* s);
i32 main(void)
    {
    Shape* s = new Shape();
    Stdio.printf("%d %d\n", s.colour(), other(s));
    return 0;
    }
XC
cat > "$W/b.xc" <<'XC'
#import "Shape.xc"
i32 other(Shape* s) { return s.area() + s.sides(); }
XC
fail=0
for t in host x86_64-linux arm64-linux win64; do
    o="$W/$t"; mkdir -p "$o"
    A=""; [ "$t" = host ] || A="-A $t"
    cp "$W/Shape1.xc" "$W/Shape.xc"
    "$XC" -q -O2 ${A} -I "$W" -c -o "$o/a.o" "$W/a.xc" > "$o/c1.log" 2>&1 \
        && "$XC" -q -O2 ${A} -I "$W" -c -o "$o/b.o" "$W/b.xc" > "$o/c2.log" 2>&1 \
        && cp "$W/Shape2.xc" "$W/Shape.xc" \
        && "$XC" -q -O2 ${A} -I "$W" -c -o "$o/a_new.o" "$W/a.xc" > "$o/c3.log" 2>&1 \
        || { echo "class-table-mismatch ($t): FAIL to compile"; cat "$o"/c*.log | head -5; fail=1; continue; }
    if "$XC" -q ${A} -o "$o/bad" "$o/a_new.o" "$o/b.o" > "$o/bad.log" 2>&1; then
        echo "class-table-mismatch ($t): FAIL, the stale pair linked"; fail=1
    elif ! grep -q "class table '.*' differs between" "$o/bad.log"; then
        echo "class-table-mismatch ($t): FAIL, refused without naming the table:"; head -3 "$o/bad.log"; fail=1
    fi
    if ! "$XC" -q ${A} -o "$o/good" "$o/a.o" "$o/b.o" > "$o/good.log" 2>&1; then
        echo "class-table-mismatch ($t): FAIL, the pair from one Shape.xc did not link:"; head -3 "$o/good.log"; fail=1
    elif [ "$t" = host ]; then
        out=$("$o/good"); [ "$out" = "7 14" ] || { echo "class-table-mismatch ($t): FAIL run: '$out'"; fail=1; }
    fi
done
[ $fail = 0 ] && echo "class-table-mismatch: ok" || exit 1
