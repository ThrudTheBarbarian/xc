#!/bin/bash
# bounds-forged.sh — -fbounds-check takes a block's header only when it is one
# (#1079). A stack array whose preceding words happen to read as a header (a
# stride, a count, the block magic: here written on purpose, in the program
# that found it a register a deeper call had saved) has no header of its own,
# and an in-range read from it must pass: in both modes when no reference count
# follows the magic (as in the program that found it; the full check aborted
# with "1 element of <stride> bytes"), and in the full mode, which also knows
# the live stack, when one does. A real out-of-range
# read from a heap block must still stop the program, in both modes.
#
#   [XCC=bin/osx/xcc-xc] bash tests/driver/bounds-forged.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCC=${XCC:-bin/$PLAT/xcc-xc}
[ "$PLAT" = osx ] && [ "$(uname -m)" = arm64 ] || { echo "bounds-forged: checked builds are arm64 macOS, nothing to check"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
# forged0: words that read as the magic with no reference count after them
# (what the program that found it had); forged1: a reference count too, which
# only the full check's stack test tells from a block.
cat > "$W/forged0.xc" <<'XC'
#import "Stdio.xc"
struct Frame { u64 stride; u64 count; u64 d; u64 w; u32 magic; u32 rc; u64 t[16]; }
u64 second(u64* p) { return p[1]; }
i32 main(void)
    {
    Frame f;
    f.count = (u64)1;
    f.magic = (u32)$58544F43;
    for (u32 i in 0..16) f.t[i] = (u64)i;
    u64 s = (u64)0;
    f.stride = (u64)8;
    s = s + second(&f.t[0]);
    f.stride = (u64)4317286960;
    s = s + second(&f.t[0]);
    f.magic = (u32)$58544F42;
    s = s + second(&f.t[0]);
    Stdio.printf("%lu\n", s);
    return 0;
    }
XC
sed -e 's/f.count = (u64)1;/f.count = (u64)1; f.rc = (u32)1;/' "$W/forged0.xc" > "$W/forged1.xc"
cat > "$W/real.xc" <<'XC'
#import "Stdio.xc"
u64 at(u64* p, u32 i) { return p[i]; }
i32 main(void)
    {
    u64* b = new u64[4];
    Stdio.printf("%lu\n", at(b, (u32)4));
    return 0;
    }
XC
for mode in -fbounds-check -fbounds-check=light; do
    # Each mode builds to its own names: on macOS a binary rewritten in place at
    # the path that just ran can be killed on its next launch (SIGKILL, no
    # output), which read as a check that lost its report.
    m=${mode#-fbounds-check}; m=${m#=}; m=${m:-full}
    progs=forged0
    [ "$mode" = -fbounds-check ] && progs="forged0 forged1"
    for p in $progs; do
        if "$XCC" -q -H . $mode -o "$W/$p-$m" "$W/$p.xc" > "$W/b" 2>&1; then
            out=$("$W/$p-$m" 2>&1)
            [ "$out" = 3 ] || { echo "FAIL bounds-forged $mode $p: an in-range read from a stack array stopped the program:"; echo "$out" | head -4; fail=1; }
        else
            echo "FAIL bounds-forged $mode $p: does not build"; head -3 "$W/b"; fail=1
        fi
    done
    if "$XCC" -q -H . $mode -o "$W/real-$m" "$W/real.xc" > "$W/b" 2>&1; then
        # A failed check writes its report straight to stderr and exits with
        # 134, so any other status means the program died before the check:
        # say which, with what it printed.
        "$W/real-$m" > "$W/o" 2>&1; rc=$?
        if [ $rc -eq 0 ]; then
            echo "FAIL bounds-forged $mode: reading b[4] of a 4-element block did not stop"; fail=1
        elif [ $rc -ne 134 ]; then
            echo "FAIL bounds-forged $mode: reading b[4] ended with status $rc, not the check's 134:"; head -3 "$W/o"; fail=1
        elif ! grep -q 'out-of-bounds\|bounds' "$W/o"; then
            echo "FAIL bounds-forged $mode: status 134 but no bounds report for b[4]:"; head -3 "$W/o"; fail=1
        fi
    else
        echo "FAIL bounds-forged $mode: the heap case does not build"; fail=1
    fi
done
[ $fail = 0 ] && echo "bounds-forged: ok"
exit $fail
