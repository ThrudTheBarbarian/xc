#!/bin/bash
# generated-names.sh — a class the compiler generates (a block literal's, a
# par block's) is its file's own (#1795). Each unit numbered them from 0, so
# two -c objects both defined BlkImpl$0: a link kept the first, and the
# second object's block ran the first's body. Two par blocks made the link
# refuse two class tables. Now each name carries its file's tag and its
# number within that file, and a par block's the par settings too.
#
#   two objects, each with a block literal, a par block and a callback, linked
#   both ways round: each runs its own block (run on this host, linked for the
#   other targets it can build for), and a library and its client, each with
#   its own block literal and par block (arm64 macOS).
#
#   bash tests/driver/generated-names.sh
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
# The target this host runs, and those it can build for: macOS arm64 needs a
# macOS host (its SDK).
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) NATIVE=arm64; TARGETS="arm64 x86_64 win64" ;;
    Linux-x86_64) NATIVE=x86_64; TARGETS="x86_64 win64" ;;
    *)            NATIVE=; TARGETS="x86_64 win64" ;;
esac
cat > "$TMP/a.xc" <<'XC'
#import "Foundation.xc"
#import "Par.xc"
void helper(void);
class Ka { u32 v; void init(u32 x) { v = x; } u32 get(void) { return v; } }
i32 main(void)
{
    block b void(void) = block void(void) { Stdio.printf("a\n"); };
    b();
    u32 acc[64];
    u32* ap = &acc[0];
    par { for (u32 i in 0..64) ap[i] = i * (u32)2; }
    Ka* k = new Ka((u32)1);
    callback f u32(void) = &k.get;
    if (f) Stdio.printf("a %u %u\n", acc[5], f());
    helper();
    return (i32)0;
}
XC
cat > "$TMP/b.xc" <<'XC'
#import "Foundation.xc"
#import "Par.xc"
class Kb { u32 w; void init(u32 x) { w = x * (u32)9; } u32 get(void) { return w; } }
void helper(void)
{
    block b void(void) = block void(void) { Stdio.printf("b\n"); };
    b();
    u32 acc[64];
    u32* ap = &acc[0];
    par { for (u32 i in 0..64) ap[i] = i * (u32)3; }
    Kb* k = new Kb((u32)2);
    callback f u32(void) = &k.get;
    if (f) Stdio.printf("b %u %u\n", acc[5], f());
}
XC
WANT=$'a\na 10 1\nb\nb 15 18'
for C in xcc xcc-xc; do
    [ -x "$BIN/$C" ] || continue
    for t in $TARGETS; do
        d="$TMP/$C-$t"; mkdir -p "$d"
        ext=o
        "$BIN/$C" -q -H "$ROOT" -A $t -c -o "$d/a.$ext" "$TMP/a.xc" 2>"$d/err" && "$BIN/$C" -q -H "$ROOT" -A $t -c -o "$d/b.$ext" "$TMP/b.xc" 2>>"$d/err" \
            || { bad "$C $t: -c failed"; sed 's/^/        /' "$d/err" | head -3; continue; }
        for order in "a b" "b a"; do
            set -- $order
            "$BIN/$C" -q -H "$ROOT" -A $t -o "$d/prog-$1$2" "$d/$1.$ext" "$d/$2.$ext" 2>"$d/lerr" \
                || { bad "$C $t: linking $1 then $2 failed"; sed 's/^/        /' "$d/lerr" | head -3; continue; }
            if [ "$t" = "$NATIVE" ]; then
                got=$("$d/prog-$1$2")
                [ "$got" = "$WANT" ] || { bad "$C $t, $1 then $2:"; echo "$got" | sed 's/^/        /'; }
            fi
        done
    done
    if [ "$(uname -s)-$(uname -m)" = Darwin-arm64 ]; then
        d="$TMP/$C-lib"; mkdir -p "$d"
        sed 's/^void helper(void)$/void helper(void)/' "$TMP/b.xc" > "$d/Helper.xc"
        printf '#import "Foundation.xc"\n#import <Helper>\n' > "$d/hdr"
        sed '/^void helper(void);$/d; s/^#import "Foundation.xc"$/#import "Foundation.xc"\n#import <Helper>/' "$TMP/a.xc" > "$d/prog.xc"
        ( cd "$d" && "$BIN/$C" -q -H "$ROOT" --emit-lib -o libHelper.dylib Helper.xc && "$BIN/$C" -q -H "$ROOT" -L . -o prog prog.xc ) 2>"$d/err" \
            || { bad "$C library: build failed"; sed 's/^/        /' "$d/err" | head -3; continue; }
        got=$(cd "$d" && ./prog)
        [ "$got" = "$WANT" ] || { bad "$C library:"; echo "$got" | sed 's/^/        /'; }
    fi
done
# One source compiled twice with different -D values: its tokens after
# preprocessing differ, so its generated names do, and each object's block
# runs its own body (run on this host).
cat > "$TMP/same.xc" <<'XC'
#import "Foundation.xc"
#if WHO == 1
void one(void)
#else
void two(void)
#endif
{
    block b void(void) = block void(void) { Stdio.printf("%d\n", (i32)WHO); };
    b();
}
XC
printf '#import "Foundation.xc"\nvoid one(void);\nvoid two(void);\ni32 main(void) { one(); two(); return (i32)0; }\n' > "$TMP/main.xc"
if [ -n "$NATIVE" ]; then
    for C in xcc xcc-xc; do
        [ -x "$BIN/$C" ] || continue
        d="$TMP/$C-defs"; mkdir -p "$d"
        A=(-q -H "$ROOT" -A $NATIVE)
        ( cd "$d" && "$BIN/$C" "${A[@]}" -DWHO=1 -c -o s1.o "$TMP/same.xc" && "$BIN/$C" "${A[@]}" -DWHO=2 -c -o s2.o "$TMP/same.xc" \
          && "$BIN/$C" "${A[@]}" -c -o m.o "$TMP/main.xc" && "$BIN/$C" "${A[@]}" -o prog m.o s1.o s2.o ) 2>"$d/err" \
            || { bad "$C -D: build failed"; sed 's/^/        /' "$d/err" | head -3; continue; }
        got=$(cd "$d" && ./prog)
        [ "$got" = $'1\n2' ] || { bad "$C -D: got:"; echo "$got" | sed 's/^/        /'; }
    done
fi
# One source compiled twice with different par settings (-fno-par-fuse
# against the default, which fuses its two blocks into one): the same
# tokens, but different par classes. A par block's name carries the par
# settings with its file's tag, so the two objects' classes do not share a
# name, and a link of both, either way round, keeps one copy of work() with
# its own classes (run on this host).
cat > "$TMP/fuse.xc" <<'XC'
#import "Foundation.xc"
#import "Par.xc"
u32 work(void)
{
    u32 x[256];
    u32 y[256];
    u32* xp = &x[0];
    u32* yp = &y[0];
    par { for (u32 i in 0..256) xp[i] = i * (u32)3; }
    par { for (u32 i in 0..256) yp[i] = i + (u32)7; }
    return x[10] + y[20];
}
XC
printf '#import "Foundation.xc"\nu32 work(void);\ni32 main(void) { Stdio.printf("%%u\\n", work()); return (i32)0; }\n' > "$TMP/fmain.xc"
if [ -n "$NATIVE" ]; then
    for C in xcc xcc-xc; do
        [ -x "$BIN/$C" ] || continue
        d="$TMP/$C-fuse"; mkdir -p "$d"
        A=(-q -H "$ROOT" -A $NATIVE)
        ( cd "$d" && "$BIN/$C" "${A[@]}" -c -o f1.o "$TMP/fuse.xc" && "$BIN/$C" "${A[@]}" -fno-par-fuse -c -o f2.o "$TMP/fuse.xc" \
          && "$BIN/$C" "${A[@]}" -c -o m.o "$TMP/fmain.xc" ) 2>"$d/err" \
            || { bad "$C settings: build failed"; sed 's/^/        /' "$d/err" | head -3; continue; }
        for order in "f1 f2" "f2 f1"; do
            set -- $order
            ( cd "$d" && "$BIN/$C" "${A[@]}" -o "prog-$1$2" m.o "$1.o" "$2.o" ) 2>"$d/lerr" \
                || { bad "$C settings: linking $1 then $2 failed"; sed 's/^/        /' "$d/lerr" | head -3; continue; }
            got=$(cd "$d" && "./prog-$1$2")
            [ "$got" = "57" ] || { bad "$C settings, $1 then $2: got:"; echo "$got" | sed 's/^/        /'; }
        done
    done
fi
# At -O0 a program keeps its standard-library files' generated classes, whose
# state binds to libRuntime's: their names must be libRuntime's, so a file's
# tag is the same in every unit that compiles it (a block in Bundle.xc was
# left undefined when the tag was the unit's). Built for each target this
# host can build for, and run on this host.
cat > "$TMP/o0.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
float a[100000];
void main(void)
{
    par { for (u32 i in 0..100000) a[i] = (float)i * 2.0; }
    Stdio.printf("%f\n", (double)a[99]);
}
XC
for C in xcc xcc-xc; do
    [ -x "$BIN/$C" ] || continue
    for t in $TARGETS; do
        [ $t = win64 ] && continue
        d="$TMP/$C-o0-$t"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$C" -q -H "$ROOT" -A $t -O0 -o prog "$TMP/o0.xc" ) 2>"$d/err" \
            || { bad "$C $t -O0: build failed"; sed 's/^/        /' "$d/err" | head -3; continue; }
        if [ "$t" = "$NATIVE" ]; then
            got=$(cd "$d" && ./prog)
            [ "$got" = "198.000000" ] || { bad "$C -O0: got:"; echo "$got" | sed 's/^/        /'; }
        fi
    done
done
[ $fail = 0 ] && echo "generated-names: ok"
exit $fail
