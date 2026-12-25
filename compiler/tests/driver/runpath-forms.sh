#!/bin/bash
# runpath-forms.sh — how a program records the directory of each library it
# needs (#1746). The dynamic loader reads the entry wherever the program runs,
# so none is relative to the working directory:
#   - a directory at or under the output's own directory is recorded relative
#     to the image: $ORIGIN/<rel> (ELF RUNPATH) or @loader_path/<rel> (Mach-O
#     LC_RPATH), and the output's directory itself adds nothing after the
#     $ORIGIN or @loader_path every such image starts with;
#   - a directory under one of the compiler's own roots (its support tree,
#     its third-party roots) is recorded absolute, wherever the output is:
#     the library belongs to the install, not to the program;
#   - any other directory is recorded absolute;
#   - a directory the loader searches anyway (the C library's, here under the
#     cross sysroot a -l is searched in) is not recorded.
# Before, a relative -L was recorded as given (`libs`), which resolves against
# the directory the program is started from.
#
# For x86_64-linux and arm64-linux (readelf) and, on a Mac, arm64 macOS
# (otool): `-L libs` with the output beside libs and elsewhere, a library
# beside the program, and on the Linux rows a -l found only in the sysroot;
# with --portable-rpath (#1919), only $ORIGIN or @loader_path.
# Each is built by XC and by REF and compared byte for byte (not the sysroot
# case, which only XC searches). On a Mac, the program and its library are
# moved to another directory together and still run.
#
#   bash tests/driver/runpath-forms.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
REF=${REF:-bin/$PLAT/xcc}
case "$XC" in /*) ;; *) XC=$PWD/$XC ;; esac
case "$REF" in /*) ;; *) REF=$PWD/$REF ;; esac
RE=$(command -v llvm-readelf || ls /opt/homebrew/opt/llvm/bin/llvm-readelf 2>/dev/null || command -v readelf)
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
W=$(cd "$W" && pwd)
ROOT=$PWD; BIN=$PWD/bin/$PLAT; TMP=$W
. tests/crossmod/row-home.sh
fail=0
runpath() { "$RE" -d "$1" 2>/dev/null | sed -n 's/.*(RUNPATH).*\[\(.*\)\]$/\1/p'; }
rpaths() { otool -l "$1" | awk '/cmd LC_RPATH/ {r = 1; next} r && /path / {print $2; r = 0}' | paste -sd: -; }

cat > "$W/foo.xc" <<'XC'
i32 foo(i32 x) { return x * 3 + 1; }
XC
cat > "$W/main.xc" <<'XC'
#import "Stdio.xc"
i32 foo(i32 x);
i32 main(void) { Stdio.printf("%d\n", foo(4)); return 0; }
XC

# check <label> <got> <want>: RT in <want> stands for the row's runtime-lib
# directory, wherever its home is.
check() {
    [ "$2" = "${3//RT/$RTD}" ] && return
    echo "FAIL $1: recorded '$2', want '${3//RT/$RTD}'"; fail=1
}

rows="x86_64-linux arm64-linux"
[ "$PLAT" = osx ] && rows="$rows host"
for t in $rows; do
    if [ $t = host ]; then A=(); ext=dylib; H=$ROOT; O=@loader_path; get=rpaths; r=arm64-macos
    else
        [ -n "$RE" ] || { echo "runpath-forms: no readelf, $t skipped"; continue; }
        H=$(homefor $t); A=(-A $t); ext=so; O='$ORIGIN'; get=runpath; r=$t
        [ -f "$H/support/runtime-lib/$t/libRuntime.so" ] || { echo "runpath-forms: no libRuntime for $t, $t skipped"; continue; }
    fi
    [ -d "$H/support/runtime-lib/$r" ] || { echo "runpath-forms: no libRuntime for $t, $t skipped"; continue; }
    RTD=$(cd "$H/support/runtime-lib/$r" && pwd)
    # Mach-O names libRuntime, which the program imports, before a -l
    # library; ELF the -l library first, as DT_NEEDED does.
    lib() { if [ $t = host ]; then echo "RT:$1"; else echo "$1:RT"; fi; }
    for n in 1 2; do
        drv=XC; [ $n = 2 ] && drv=REF
        cc=${!drv}
        D="$W/$t-$n"; mkdir -p "$D/libs" "$D/out" "$D/here"
        (cd "$D/libs" && "$cc" -q -O2 ${A[@]+"${A[@]}"} -H "$H" --emit-lib "$W/foo.xc" -o libfoo.$ext) > "$D/err" 2>&1 \
            && cp "$D/libs/libfoo.$ext" "$D/here/" \
            || { echo "FAIL $t ($drv): the library does not build: $(grep -m1 -i error "$D/err")"; fail=1; continue; }
        # -L libs, the output beside it: relative to the image.
        (cd "$D" && "$cc" -q -O2 ${A[@]+"${A[@]}"} -H "$H" -L libs -lfoo -o prog "$W/main.xc") >> "$D/err" 2>&1 \
            && check "$t ($drv) -L libs, output in ." "$($get "$D/prog")" "$O:$(lib "$O/libs")" \
            || { [ -f "$D/prog" ] || { echo "FAIL $t ($drv): -L libs does not link: $(grep -m1 -i error "$D/err")"; fail=1; }; }
        # -L libs, the output in a sibling directory: absolute.
        (cd "$D" && "$cc" -q -O2 ${A[@]+"${A[@]}"} -H "$H" -L libs -lfoo -o out/prog "$W/main.xc") >> "$D/err" 2>&1 \
            && check "$t ($drv) -L libs, output in out/" "$($get "$D/out/prog")" "$O:$(lib "$D/libs")" \
            || { [ -f "$D/out/prog" ] || { echo "FAIL $t ($drv): -o out/prog does not link: $(grep -m1 -i error "$D/err")"; fail=1; }; }
        # The library beside the program: nothing after $ORIGIN / @loader_path.
        (cd "$D" && "$cc" -q -O2 ${A[@]+"${A[@]}"} -H "$H" -L here -lfoo -o here/prog "$W/main.xc") >> "$D/err" 2>&1 \
            && check "$t ($drv) library beside the program" "$($get "$D/here/prog")" "$O:RT" \
            || { [ -f "$D/here/prog" ] || { echo "FAIL $t ($drv): -L here does not link: $(grep -m1 -i error "$D/err")"; fail=1; }; }
        # A library in a third-party root of the compiler's ($XCC_3P), the
        # output above it: absolute, as the install's own 3p is. It belongs
        # to the install, not to the program.
        mkdir -p "$D/3p/acme" && cp "$D/libs/libfoo.$ext" "$D/3p/acme/"
        (cd "$D" && env XCC_3P="$D/3p" "$cc" -q -O2 ${A[@]+"${A[@]}"} -H "$H" -L 3p/acme -lfoo -o prog3p "$W/main.xc") >> "$D/err" 2>&1 \
            && check "$t ($drv) -L in a third-party root, output above it" "$($get "$D/prog3p")" "$O:$(lib "$D/3p/acme")" \
            || { [ -f "$D/prog3p" ] || { echo "FAIL $t ($drv): -L 3p/acme does not link: $(grep -m1 -i error "$D/err")"; fail=1; }; }
        # --portable-rpath (#1919): the install's libraries, libRuntime and
        # the third-party root's, are looked for beside the program, which
        # the $ORIGIN or @loader_path entry covers; nothing else is recorded.
        (cd "$D" && env XCC_3P="$D/3p" "$cc" -q -O2 ${A[@]+"${A[@]}"} -H "$H" --portable-rpath -L 3p/acme -lfoo -o progp "$W/main.xc") >> "$D/err" 2>&1 \
            && check "$t ($drv) --portable-rpath" "$($get "$D/progp")" "$O" \
            || { [ -f "$D/progp" ] || { echo "FAIL $t ($drv): --portable-rpath does not link: $(grep -m1 -i error "$D/err")"; fail=1; }; }
    done
    # Both drivers' images, byte for byte (the absolute entry names each one's
    # directory: compared with that name, of one length, made the same).
    for f in prog out/prog here/prog prog3p progp libs/libfoo.$ext; do
        a="$W/$t-1/$f"; b="$W/$t-2/$f"
        [ -f "$a" ] && [ -f "$b" ] || continue
        # A Mach-O image's signature hashes its pages: compared unsigned.
        if [ $t = host ]; then
            cp "$a" "$W/a.cmp" && cp "$b" "$W/b.cmp" && a="$W/a.cmp" && b="$W/b.cmp"
            codesign --remove-signature "$a" 2>/dev/null; codesign --remove-signature "$b" 2>/dev/null
        fi
        if ! cmp -s <(perl -pe "s|\Q$t-1\E|$t-0|g" "$a") <(perl -pe "s|\Q$t-2\E|$t-0|g" "$b"); then
            echo "FAIL $t: the drivers' $f differ"; fail=1
        fi
    done
    if [ $t = host ]; then
        # Moved together, the program still finds its library.
        M="$W/moved"; mkdir -p "$M/libs"
        cp "$W/host-1/prog" "$M/" && cp "$W/host-1/libs/libfoo.dylib" "$M/libs/"
        rm -rf "${W:?}/host-1/libs"
        got=$(cd / && "$M/prog" 2>&1)
        [ "$got" = 13 ] || { echo "FAIL host: the moved program printed '$got', want 13"; fail=1; }
        # The --portable-rpath program, shipped with its libraries beside it.
        P="$W/shipped"; mkdir -p "$P"
        cp "$W/host-1/progp" "$W/host-1/3p/acme/libfoo.dylib" "$RTD/libRuntime.dylib" "$P/"
        rm -rf "${W:?}/host-1/3p"
        got=$(cd / && "$P/progp" 2>&1)
        [ "$got" = 13 ] || { echo "FAIL host: the --portable-rpath program beside its libraries printed '$got', want 13"; fail=1; }
        continue
    fi
    # A -l found only in the cross sysroot's C library directory (XC alone
    # searches one): not recorded. Not on the row's own host, which has none.
    case "$t:$(uname -m)" in x86_64-linux:x86_64|arm64-linux:aarch64|arm64-linux:arm64) [ "$PLAT" = linux ] && continue ;; esac
    triple=x86_64-linux-gnu; var=XTC_X86_64_LINUX_ROOT
    [ $t = arm64-linux ] && { triple=aarch64-linux-gnu; var=XTC_ARM64_LINUX_ROOT; }
    S="$W/sysroot-$t"; mkdir -p "$S/usr/lib/$triple"
    cp "$W/$t-1/libs/libfoo.so" "$S/usr/lib/$triple/libsysfoo.so"
    (cd "$W/$t-1" && env $var="$S" "$XC" -q -O2 -A $t -H "$H" -l:libsysfoo.so -o sprog "$W/main.xc") >> "$W/$t-1/err" 2>&1 \
        && check "$t (XC) -l from the sysroot" "$(runpath "$W/$t-1/sprog")" '$ORIGIN:RT' \
        || { [ -f "$W/$t-1/sprog" ] || { echo "FAIL $t (XC): -l:libsysfoo.so does not link: $(grep -m1 -i error "$W/$t-1/err")"; fail=1; }; }
done
[ $fail = 0 ] && echo "runpath-forms: ok" || echo "--- runpath-forms: FAIL ---"
exit $fail
