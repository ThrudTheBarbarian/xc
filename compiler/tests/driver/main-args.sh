#!/bin/bash
# main-args.sh — the documented entry point `i16 main(u8 numArgs, string
# args[])` receives the program's arguments (#1049): an unsized array
# parameter is a pointer, so args[i] is the i-th argument. It was passed as a
# zero-size array: args[0] read as garbage and args[1] crashed. Runs a program
# with two arguments (one with a space) natively and, where node is found,
# as wasm32.
#
#   bash tests/driver/main-args.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
[ -x "$XC" ] || { echo "main-args: no compiler at $XC"; exit 2; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/p.xc" <<'XC'
#import "Stdio.xc"
i16 main(u8 numArgs, string args[])
    {
    Stdio.printf("%u\n", (u32)numArgs);
    for (u8 i = 1; i < numArgs; i++)
        Stdio.printf("[%s]\n", args[i]);
    return 0;
    }
XC
want=$(printf '3\n[one]\n[two words]')
fail=0
"$XC" -q -H . -o "$W/p" "$W/p.xc" > "$W/b" 2>&1 || { echo "FAIL main-args: does not build"; head -3 "$W/b"; exit 1; }
got=$("$W/p" one "two words" 2>&1)
[ "$got" = "$want" ] && echo "  ok: native" || { echo "FAIL main-args: native printed '$got'"; fail=1; }
NODE=$(ls /opt/homebrew/bin/node 2>/dev/null || command -v node)
if [ -n "$NODE" ]; then
    "$XC" -q -A wasm32 -H . -o "$W/w" "$W/p.xc" > "$W/bw" 2>&1 || { echo "FAIL main-args: wasm32 does not build"; head -3 "$W/bw"; exit 1; }
    got=$("$NODE" "$W/w.js" one "two words" 2>&1)
    [ "$got" = "$want" ] && echo "  ok: wasm32" || { echo "FAIL main-args: wasm32 printed '$got'"; fail=1; }
fi
[ $fail = 0 ] && echo "--- main-args: pass ---" || echo "--- main-args: FAIL ---"
exit $fail
