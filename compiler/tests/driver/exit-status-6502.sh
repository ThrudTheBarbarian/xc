#!/bin/bash
# exit-status-6502.sh — on xt6502, a program's exit status reaches the
# simulator however the program ends (#1984): returned from main,
# System.exit(n), and a failed check (status 134). System.exit used to leave
# the high byte in A, so every status below 256 came back as 0.
set -u
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")/../.." || exit 1
SIM=bin/$XC_PLAT/xcc-sim-6502
[ -x "$SIM" ] || { echo "SKIP exit-status-6502: no $SIM"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT

mk() {  # name, main's body
    printf '#import "Foundation.xc"\n#import "System.xc"\n#import "Checked.xc"\ni32 main(void)\n{\n%s\n}\n' "$2" > "$W/$1.xc"
}
mk ret42   '    return 42;'
mk exit0   '    System.exit((i16)0);
    return 9;'
mk exit1   '    System.exit((i16)1);
    return 9;'
mk exit134 '    System.exit((i16)134);
    return 9;'
mk exit255 '    System.exit((i16)255);
    return 9;'
mk check   '    _xt_check_abort();
    return 9;'

fail=0
for c in bin/$XC_PLAT/xcc bin/$XC_PLAT/xcc-xc; do
    [ -x "$c" ] || continue
    n=$(basename "$c")
    for O in 0 2; do
        for t in ret42:42 exit0:0 exit1:1 exit134:134 exit255:255 check:134; do
            name=${t%%:*}; want=${t#*:}
            if ! "$c" -q -O$O -A 6502 -H . -o "$W/$name.xex" "$W/$name.xc" > "$W/e" 2>&1; then
                echo "FAIL $n O$O $name: no build: $(head -c 300 "$W/e")"; fail=1; continue
            fi
            ( cd "$W" && perl -e 'alarm 60; exec @ARGV' "$OLDPWD/$SIM" -m xt -d "$W/$name.xex" < /dev/null > /dev/null 2>&1 ); rc=$?
            if [ "$rc" = "$want" ]; then echo "PASS $n O$O $name"; else echo "FAIL $n O$O $name: status $rc, want $want"; fail=1; fi
        done
    done
done
exit $fail
