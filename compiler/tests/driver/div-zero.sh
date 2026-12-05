#!/bin/bash
# div-zero.sh — an integer divide or remainder by zero stops an xc program on
# every target: "xcc: <file>:<line>:<col>: integer division by zero" on its
# error stream and exit status 70, after whatever it printed before. Both
# compilers; each target's leg runs where its runner is (the host for arm64
# macOS or x86-64 Linux, node for wasm32, the simulators for the 68000 and
# the 6502). The 6502 has no error stream: there the status alone says it.
set -u
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
SIM65=bin/$XC_PLAT/xcc-sim-6502
SIM68=bin/$XC_PLAT/xcc-sim-68k
NODE=${NODE:-node}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT

# Each case: a program whose last divide has a zero divisor, the site it must
# name, and what it prints first. The earlier divides (literal and variable
# divisors that are not zero) must still give their quotients.
cat > "$W/sdiv.xc" <<'EOF'
#import "Stdio.xc"
i32 q(i32 a, i32 b) { return a / b; }
i32 main(void)
{
    i32 seven = 7;
    Stdio.printf("%d %d\n", q(85, seven), 85 / 4);
    Stdio.printf("%d\n", q(1, seven - 7));
    return 0;
}
EOF
printf 'sdiv.xc:2:32\n' > "$W/sdiv.site"
printf '12 21\n' > "$W/sdiv.out"

cat > "$W/urem.xc" <<'EOF'
#import "Stdio.xc"
u16 r(u16 a, u16 b) { return a % b; }
i32 main(void)
{
    u16 three = (u16)3;
    Stdio.printf("%d\n", (i32)r((u16)10, three));
    Stdio.printf("%d\n", (i32)r((u16)10, (u16)(three - (u16)3)));
    return 0;
}
EOF
printf 'urem.xc:2:32\n' > "$W/urem.site"
printf '1\n' > "$W/urem.out"

cat > "$W/compound.xc" <<'EOF'
#import "Stdio.xc"
i32 main(void)
{
    i32 x = 100;
    i32 d = 3;
    x /= d;
    Stdio.printf("%d\n", x);
    d = d - 3;
    x %= d;
    Stdio.printf("%d\n", x);
    return 0;
}
EOF
printf 'compound.xc:9:7\n' > "$W/compound.site"
printf '33\n' > "$W/compound.out"

fail=0
check() {   # name target got-out got-err rc
    local name=$1 tgt=$2 out=$3 err=$4 rc=$5 c=$6
    local want="xcc: $(cat "$W/$name.site"): integer division by zero"
    if [ "$rc" != 70 ]; then echo "FAIL $c $tgt $name: status $rc, want 70"; fail=1; return; fi
    if ! cmp -s <(tr -d '\r' < "$out" | sed '/^$/d') "$W/$name.out"; then
        echo "FAIL $c $tgt $name: output"; diff "$W/$name.out" "$out" | sed 's/^/    /'; fail=1; return; fi
    if [ -n "$err" ] && ! grep -qxF "$want" <(tr -d '\r' < "$err"); then
        echo "FAIL $c $tgt $name: want '$want', got:"; sed 's/^/    /' "$err"; fail=1; return; fi
    echo "PASS $c $tgt $name"
}

for c in bin/$XC_PLAT/xcc bin/$XC_PLAT/xcc-xc; do
    [ -x "$c" ] || continue
    n=$(basename "$c")
    for name in sdiv urem compound; do
        for O in 0 2; do
            # The host.
            host=arm64; [ "$XC_PLAT" = linux ] && host=x86_64
            if "$c" -q -O$O -A $host -H . -o "$W/$name" "$W/$name.xc" > "$W/e" 2>&1; then
                "$W/$name" > "$W/o" 2> "$W/x"; check $name "$host-O$O" "$W/o" "$W/x" $? $n
            else echo "FAIL $n $host $name: no build: $(head -c 300 "$W/e")"; fail=1; fi
            # wasm32 under node.
            if command -v "$NODE" > /dev/null 2>&1; then
                if "$c" -q -O$O -A wasm32 -H . -o "$W/$name" "$W/$name.xc" > "$W/e" 2>&1; then
                    "$NODE" "$W/$name.js" > "$W/o" 2> "$W/x"; check $name "wasm32-O$O" "$W/o" "$W/x" $? $n
                else echo "FAIL $n wasm32 $name: no build: $(head -c 300 "$W/e")"; fail=1; fi
            fi
            # The 68000 under its simulator (GEMDOS Cconws is the console, so
            # the message is in the output stream after the program's own).
            if [ -x "$SIM68" ]; then
                if "$c" -q -O$O -A m68k -H . -o "$W/$name.prg" "$W/$name.xc" > "$W/e" 2>&1; then
                    "$ROOT/$SIM68" "$W/$name.prg" > "$W/all" 2>/dev/null; rc=$?
                    want="xcc: $(cat "$W/$name.site"): integer division by zero"
                    grep -vxF "$want" <(tr -d '\r' < "$W/all") > "$W/o"
                    if grep -qxF "$want" <(tr -d '\r' < "$W/all"); then : > "$W/x"; else echo "(no message)" > "$W/x"; fi
                    check $name "m68k-O$O" "$W/o" "" $rc $n
                    [ -s "$W/x" ] && { echo "FAIL $n m68k-O$O $name: no message"; fail=1; }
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
