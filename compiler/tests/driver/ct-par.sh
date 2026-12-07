#!/bin/bash
# ct-par.sh — --par-style=auto lifts no loop of a :constantTime function
# (#1040): a par launch, and where par auto learned to run it, take time that
# depends on the machine's load and on earlier runs. The same loop in a plain
# function is lifted, so the program is one auto would act on. Both
# compilers; the program's output is the same either way.
#
#   bash tests/driver/ct-par.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/cp.xc" <<'XC'
#import "Stdio.xc"
u32 a[131072];
u32 b[131072];
void plainMix(u32 m)
{
    for (i32 i = 0; i < 131072; i++)
        a[i] = (a[i] * (u32)2654435761) ^ m;
}
void ctMix(u32 m) :constantTime
{
    for (i32 i = 0; i < 131072; i++)
        b[i] = (b[i] * (u32)2654435761) ^ m;
}
i32 main(void)
{
    for (i32 i = 0; i < 131072; i++)
    {
        a[i] = (u32)i;
        b[i] = (u32)i;
    }
    plainMix((u32)7);
    ctMix((u32)7);
    u32 sa = (u32)0;
    u32 sb = (u32)0;
    for (i32 i = 0; i < 131072; i++)
    {
        sa = sa ^ a[i];
        sb = sb ^ b[i];
    }
    Stdio.printf("%u %u\n", sa, sb);
    return 0;
}
XC
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -q -O2 -H . --par-style=auto -Wpar-auto -o "$W/cp.$C" "$W/cp.xc" > "$W/$C.err" 2>&1 \
        || { echo "FAIL ct-par ($C): does not build: $(head -c 300 "$W/$C.err")"; fail=1; continue; }
    sed -E 's/\x1b\[[0-9;]*m//g' "$W/$C.err" > "$W/$C.txt"
    grep -q "cp.xc:6:5: warning: this loop became a 'par' block" "$W/$C.txt" \
        || { echo "FAIL ct-par ($C): the plain function's loop is not lifted, so the test shows nothing"; sed 's/^/    /' "$W/$C.err" | head -5; fail=1; }
    grep -q "cp.xc:11:5: warning: this loop became a 'par' block" "$W/$C.txt" \
        && { echo "FAIL ct-par ($C): the :constantTime function's loop is lifted"; fail=1; }
    out=$("$W/cp.$C")
    [ "$out" = "$(echo "$out" | awk '{print $1" "$1}')" ] \
        || { echo "FAIL ct-par ($C): the two loops disagree: $out"; fail=1; }
done
[ "$fail" = 0 ] && echo "ct-par: ok"
exit $fail
