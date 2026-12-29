#!/bin/bash
# secret-ipc.sh — `secret:` on an :ipc method's parameter or reply parameter
# is for Data* or SharedBuffer* (#1605, part 5): anything else is an error
# naming the parameter's type, as tests/driver/secret-ipc/expected.txt lists
# (a secret u32 parameter, a secret String* reply parameter). The working
# cases, `secret: Data*` and `secret: SharedBuffer*`, are
# tests/fixtures/ipc_secret.xc and tests/fixtures/ipc_secret_sharedbuffer.xc.
#
#   bash tests/driver/secret-ipc.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/secret-ipc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    : > "$W/got"
    for f in param reply; do
        if NO_COLOR=1 "$XC" -O2 -H . -o "$W/b" $D/$f.xc > "$W/out" 2>&1; then
            echo "FAIL secret-ipc: $C builds $f.xc"; fail=1
        fi
        sed 's/\x1b\[[0-9;]*m//g' "$W/out" | grep 'error: ' | sed -E 's|^.*/||' >> "$W/got"
    done
    diff -u $D/expected.txt "$W/got" > "$W/diff" || { echo "FAIL secret-ipc: $C"; cat "$W/diff"; fail=1; }
done
[ $fail = 0 ] && echo "secret-ipc: ok"
exit $fail
