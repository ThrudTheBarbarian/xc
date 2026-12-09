#!/bin/bash
# c-wasm32-multi.sh — an xc file and a C file in one command for wasm32
# (#1092): `xcc -A wasm32 main.xc c.c` builds one module (wasm32 has no
# object files: the C file is compiled whole by clang and taken into the
# xc program's module), and the xc program's call to the C function returns
# what it does natively. -c for wasm32 is refused with a message that names
# the one-command form. Skipped without a clang for wasm32, wasi-libc or Node.
#
#   bash tests/par/c-wasm32-multi.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
XC=${XC:-bin/osx/xcc-xc}
wcc=""
for c in "${XTC_WASM_CLANG:-}" /opt/homebrew/opt/llvm/bin/clang /usr/local/opt/llvm/bin/clang clang; do
    [ -n "$c" ] && "$c" -target wasm32-wasip1 -c -x c /dev/null -o /dev/null >/dev/null 2>&1 && { wcc=$c; break; }
done
[ -n "$wcc" ] || { echo "--- c-wasm32-multi: skipped (no clang for wasm32) ---"; exit 0; }
command -v node >/dev/null 2>&1 || { echo "--- c-wasm32-multi: skipped (no node) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
D=tests/par/c-wasm32-multi
fail=0
"$XC" -q -O2 -H . -o "$W/native" $D/main.xc $D/c.c > "$W/bn" 2>&1 || { echo "FAIL c-wasm32-multi: the native build"; head -3 "$W/bn"; fail=1; }
"$XC" -q -O2 -A wasm32 -H . -o "$W/m.wasm" $D/main.xc $D/c.c > "$W/bw" 2>&1 || { echo "FAIL c-wasm32-multi: does not build"; head -3 "$W/bw"; fail=1; }
if [ $fail = 0 ]; then
    want=$("$W/native"); got=$(cd "$W" && timeout 30 node m.js 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL c-wasm32-multi: '$got', natively '$want'"; fail=1; }
fi
"$XC" -q -A wasm32 -H . -c -o "$W/x.o" $D/c.c > "$W/bc" 2>&1 && { echo "FAIL c-wasm32-multi: -c built something"; fail=1; }
grep -q 'in one command' "$W/bc" || { echo "FAIL c-wasm32-multi: -c's message"; head -2 "$W/bc"; fail=1; }
[ $fail = 0 ] && echo "--- c-wasm32-multi: ok ---"
exit $fail
