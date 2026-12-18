#!/bin/bash
# auto-no-runtime.sh — a program whose loops --par-style=auto lifted, and
# par-check then demoted every one, carries no par runtime (#1709).
#
# The parser judges a loop's shape before it can see what the loop's calls do,
# and imports the par runtime for it; par-check later finds the call allocates
# and demotes the block to a serial run. The front end then builds the unit
# once more without the runtime, so it is the program --par-style=cpu builds:
# no Par$warmUp in main, no ParImpl class, and the same warnings and trace
# lines as before, each printed once. Both compilers:
#   - every loop demoted: the assembly is --par-style=cpu's; -Wpar-auto says
#     why each loop runs serially, once; XC_PAR_AUTO_TRACE lists each loop once;
#   - one loop kept as a block and one demoted: main still warms par up;
#   - a program that imports Par.xc itself: unchanged, main warms par up.
# Every program prints what it should.
#
#   bash tests/par/auto-no-runtime.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/demoted.xc" <<'XC'
#import "Stdio.xc"
class Res
{
    u32 id;
    void init(u32 v) { id = v; }
}
i32 main(void)
{
    for (u32 i = (u32)0; i < (u32)3; i = i + (u32)1) { Stdio.printf("line %d\n", (i32)i); }
    u32 sum = (u32)0;
    for (u32 i = (u32)10; i < (u32)13; i = i + (u32)1) { Res* r = new Res(i); sum = sum + r.id; }
    Stdio.printf("sum %d\n", (i32)sum);
    return (i32)0;
}
XC
printf 'line 0\nline 1\nline 2\nsum 33\n' > "$W/demoted.want"
cat > "$W/mixed.xc" <<'XC'
#import "Stdio.xc"
i32 main(void)
{
    i32* a = new i32[100000];
    for (u32 i = (u32)0; i < (u32)100000; i = i + (u32)1) { a[i] = (i32)i * (i32)3; }
    for (u32 i = (u32)0; i < (u32)2; i = i + (u32)1) { Stdio.printf("a %d\n", a[i + (u32)1]); }
    return (i32)0;
}
XC
printf 'a 3\na 6\n' > "$W/mixed.want"
cat > "$W/own.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
i32 main(void)
{
    for (u32 i = (u32)0; i < (u32)2; i = i + (u32)1) { Stdio.printf("own %d\n", (i32)i); }
    return (i32)0;
}
XC
printf 'own 0\nown 1\n' > "$W/own.want"
fail=0
warms() { grep -q 'Par\$warmUp' "$1"; }
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    for p in demoted mixed own; do
        "$XC" -q -O2 -H . -S -o "$W/$p.$C.s" "$W/$p.xc" > "$W/b" 2>&1 || { echo "FAIL auto-no-runtime ($C, $p): no -S: $(head -c 300 "$W/b")"; fail=1; continue; }
        "$XC" -q -O2 -H . -o "$W/$p.$C" "$W/$p.xc" > "$W/b" 2>&1 || { echo "FAIL auto-no-runtime ($C, $p): no build: $(head -c 300 "$W/b")"; fail=1; continue; }
        XC_PAR=cpu "$W/$p.$C" > "$W/o" 2>&1
        cmp -s "$W/o" "$W/$p.want" || { echo "FAIL auto-no-runtime ($C, $p): printed '$(head -c 200 "$W/o")'"; fail=1; }
    done
    [ -f "$W/demoted.$C.s" ] || continue
    warms "$W/demoted.$C.s" && { echo "FAIL auto-no-runtime ($C): every loop demoted, yet main warms par up"; fail=1; }
    grep -q 'ParImpl\$' "$W/demoted.$C.s" && { echo "FAIL auto-no-runtime ($C): every loop demoted, yet a ParImpl class is left"; fail=1; }
    "$XC" -q -O2 -H . -S --par-style=cpu -o "$W/demoted.$C.cpu.s" "$W/demoted.xc" > /dev/null 2>&1
    cmp -s "$W/demoted.$C.s" "$W/demoted.$C.cpu.s" || { echo "FAIL auto-no-runtime ($C): the assembly differs from --par-style=cpu's"; fail=1; }
    "$XC" -q -O2 -H . -Wpar-auto -o "$W/d.w" "$W/demoted.xc" > "$W/w" 2>&1
    n=$(grep -c 'runs serially' "$W/w")
    [ "$n" = 2 ] || { echo "FAIL auto-no-runtime ($C): -Wpar-auto gave $n 'runs serially' warnings, not 2: $(head -c 400 "$W/w")"; fail=1; }
    XC_PAR_AUTO_TRACE=1 "$XC" -q -O2 -H . -o "$W/d.t" "$W/demoted.xc" > "$W/t" 2>&1
    n=$(grep -c '^par-auto-trace: .*demoted.xc' "$W/t")
    [ "$n" = 2 ] || { echo "FAIL auto-no-runtime ($C): the trace listed $n lines, not 2: $(head -c 400 "$W/t")"; fail=1; }
    [ -f "$W/mixed.$C.s" ] && ! warms "$W/mixed.$C.s" && { echo "FAIL auto-no-runtime ($C): a kept block, yet main does not warm par up"; fail=1; }
    [ -f "$W/own.$C.s" ] && ! warms "$W/own.$C.s" && { echo "FAIL auto-no-runtime ($C): Par.xc imported by the program, yet main does not warm par up"; fail=1; }
done
[ $fail = 0 ] && echo "--- auto-no-runtime: ok ---"
exit $fail
