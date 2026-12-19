#!/bin/bash
# elf-runpath.sh — every Linux ELF row records one RUNPATH rule (#1618): an
# image's DT_RUNPATH is $ORIGIN, then the directory of each shared library it
# needs (-l libraries, imported xc libraries, libRuntime), in DT_NEEDED order,
# each once; an image that needs none has no RUNPATH. Before, x86-64 Linux
# left out the -l libraries' directories, which arm64 Linux recorded, and gave
# a library with no shared dependencies (libRuntime itself) a RUNPATH of
# $ORIGIN, which arm64 Linux did not.
#
# For x86_64-linux and arm64-linux: a program linked with `-L <dir> -lfoo`, a
# program that imports an xc library from another directory, and a library
# built without libRuntime (needing no shared library, as libRuntime itself),
# each built by XC and by REF and compared byte for byte. The programs are
# built into a directory of their own, so each library's directory is
# recorded absolute (runpath-forms.sh has the other forms, #1746).
#
#   bash tests/driver/elf-runpath.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
REF=${REF:-bin/$PLAT/xcc}
case "$XC" in /*) ;; *) XC=$PWD/$XC ;; esac
case "$REF" in /*) ;; *) REF=$PWD/$REF ;; esac
RE=$(command -v llvm-readelf || ls /opt/homebrew/opt/llvm/bin/llvm-readelf 2>/dev/null || command -v readelf)
[ -n "$RE" ] || { echo "elf-runpath: no readelf, skipped"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
# The rows' libRuntime: a gate tree builds only the host's, so a row's is
# built into a home of its own (row-home.sh).
ROOT=$PWD; BIN=$PWD/bin/$PLAT; TMP=$W
. tests/crossmod/row-home.sh
fail=0
runpath() { "$RE" -d "$1" 2>/dev/null | sed -n 's/.*(RUNPATH).*\[\(.*\)\]$/\1/p'; }

cat > "$W/foo.xc" <<'XC'
i32 foo(i32 x) { return x * 3 + 1; }
XC
cat > "$W/bar.xc" <<'XC'
i32 bar(i32 x) { return x + 100; }
XC
cat > "$W/lmain.xc" <<'XC'
#import "Stdio.xc"
i32 foo(i32 x);
i32 main(void) { Stdio.printf("%d\n", foo(4)); return 0; }
XC
cat > "$W/imain.xc" <<'XC'
#import "Stdio.xc"
#import <bar>
i32 main(void) { Stdio.printf("%d\n", bar(4)); return 0; }
XC

for t in x86_64-linux arm64-linux; do
    H=$(homefor $t)
    [ -f "$H/support/runtime-lib/$t/libRuntime.so" ] || { echo "elf-runpath: no libRuntime for $t, $t skipped"; continue; }
    for n in 1 2; do
        drv=XC; [ $n = 2 ] && drv=REF
        cc=${!drv}
        D="$W/$t-$n"; mkdir -p "$D/ldir" "$D/idir" "$D/bin"
        if ! (cd "$D/ldir" && "$cc" -q -O2 -A $t -H "$H" --emit-lib "$W/foo.xc" -o libfoo.so) > "$D/err" 2>&1 \
           || ! (cd "$D/idir" && "$cc" -q -O2 -A $t -H "$H" --emit-lib "$W/bar.xc" -o libbar.so) >> "$D/err" 2>&1; then
            echo "FAIL $t ($drv): a library does not build: $(grep -m1 -i error "$D/err")"; fail=1; continue
        fi
        "$cc" -q -O2 -A $t -H "$H" -L "$D/ldir" -lfoo -o "$D/bin/lprog" "$W/lmain.xc" >> "$D/err" 2>&1 \
            || { echo "FAIL $t ($drv): -lfoo does not link: $(grep -m1 -i error "$D/err")"; fail=1; }
        "$cc" -q -O2 -A $t -H "$H" -L "$D/idir" -o "$D/bin/iprog" "$W/imain.xc" >> "$D/err" 2>&1 \
            || { echo "FAIL $t ($drv): the import does not link: $(grep -m1 -i error "$D/err")"; fail=1; }
        (cd "$D" && "$cc" -q -O2 -A $t -H "$H" --emit-lib --no-runtime-lib "$W/foo.xc" -o libnodeps.so) >> "$D/err" 2>&1 \
            || { echo "FAIL $t ($drv): a library without libRuntime does not build: $(grep -m1 -i error "$D/err")"; fail=1; }
        # The runtime's directory is the row's runtime-lib, wherever its home is.
        [ -f "$D/bin/lprog" ] && { got=$(runpath "$D/bin/lprog")
            case "$got" in "\$ORIGIN:$D/ldir:"*/runtime-lib/$t) ;;
                *) echo "FAIL $t ($drv): -L/-l program RUNPATH '$got', want \$ORIGIN:$D/ldir:<runtime-lib/$t>"; fail=1 ;; esac; }
        [ -f "$D/bin/iprog" ] && { got=$(runpath "$D/bin/iprog")
            case "$got" in "\$ORIGIN:$D/idir:"*/runtime-lib/$t) ;;
                *) echo "FAIL $t ($drv): importing program RUNPATH '$got', want \$ORIGIN:$D/idir:<runtime-lib/$t>"; fail=1 ;; esac; }
        [ -f "$D/ldir/libfoo.so" ] && { got=$(runpath "$D/ldir/libfoo.so")
            case "$got" in "\$ORIGIN:"*/runtime-lib/$t) ;;
                *) echo "FAIL $t ($drv): library RUNPATH '$got', want \$ORIGIN:<runtime-lib/$t>"; fail=1 ;; esac; }
        [ -f "$D/libnodeps.so" ] && { got=$(runpath "$D/libnodeps.so")
            [ -z "$got" ] || { echo "FAIL $t ($drv): a library that needs no shared library has RUNPATH '$got', want none"; fail=1; }; }
    done
    # Both drivers' images, byte for byte (each built in its own directory,
    # which the RUNPATH names: compared with that name, of one length, made
    # the same).
    for f in bin/lprog bin/iprog ldir/libfoo.so idir/libbar.so libnodeps.so; do
        a="$W/$t-1/$f"; b="$W/$t-2/$f"
        [ -f "$a" ] && [ -f "$b" ] || continue
        if ! cmp -s <(perl -pe "s|\Q$t-1\E|$t-0|g" "$a") <(perl -pe "s|\Q$t-2\E|$t-0|g" "$b"); then
            echo "FAIL $t: the drivers' $f differ"; fail=1
        fi
    done
done
[ $fail = 0 ] && echo "elf-runpath: ok" || echo "--- elf-runpath: FAIL ---"
exit $fail
