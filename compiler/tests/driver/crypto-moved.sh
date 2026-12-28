#!/bin/bash
# crypto-moved.sh — SHA-1, SHA-256, SHA-512, Ed25519 and SecureRandom live in
# the Crypto framework, not the standard library (#1794).
#
# Checked, for each of the five names:
#   * a program's own `#import "<Name>.xc"` stops with an error that says to
#     write `#use <Crypto>` (and the -I form for a target without libraries);
#   * the same program builds with `-I` naming the framework's lib/ and src/,
#     and runs.
# And a program that imports Bundle.xc, a standard-library file that uses
# SHA-256 itself, still builds and runs: the standard library finds the
# framework's files where a program does not.
#
#   bash tests/driver/crypto-moved.sh          (XC=... to choose the compiler)
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
case "$XC" in /*) ;; *) XC=$ROOT/$XC ;; esac
W=$(mktemp -d /tmp/crypto-moved.XXXX); trap 'rm -rf "${W:?}"' EXIT
FW=$ROOT/../frameworks/crypto
fail=0
bad() { echo "FAIL crypto-moved: $*"; fail=1; }

for n in Sha1 Sha256 Sha512 Ed25519 SecureRandom; do
    printf '#import "Stdio.xc"\n#import "%s.xc"\ni32 main(void) { Stdio.printf("ok\\n"); return 0; }\n' "$n" > "$W/$n.xc"
    if "$XC" -q -o "$W/$n" "$W/$n.xc" > "$W/$n.err" 2>&1; then
        bad "$n: a program's own #import \"$n.xc\" built"
    elif ! sed 's/\x1b\[[0-9;]*m//g' "$W/$n.err" | grep -qF "$n.xc has moved to the Crypto framework: write #use <Crypto> instead; on a target without libraries, #import Crypto.xc with -I frameworks/crypto/src -I frameworks/crypto/lib"; then
        bad "$n: the error does not say what to write instead"; sed 's/^/    /' "$W/$n.err" | head -5
    fi
    if "$XC" -q -I "$FW/src" -I "$FW/lib" -o "$W/$n" "$W/$n.xc" > "$W/$n.err2" 2>&1; then
        [ "$("$W/$n")" = ok ] || bad "$n: built with -I, but does not run"
    else
        bad "$n: does not build with -I naming the framework"; sed 's/^/    /' "$W/$n.err2" | head -5
    fi
done

printf '#import "Stdio.xc"\n#import "Bundle.xc"\ni32 main(void) { Stdio.printf("bundle %%d\\n", Bundle.main() != (Bundle*)0 ? 1 : 0); return 0; }\n' > "$W/bundle.xc"
if "$XC" -q -o "$W/bundle" "$W/bundle.xc" > "$W/bundle.err" 2>&1; then
    out=$("$W/bundle")
    [ "$out" = "bundle 1" ] || bad "a program importing Bundle.xc printed '$out'"
else
    bad "a program importing Bundle.xc does not build"; sed 's/^/    /' "$W/bundle.err" | head -5
fi

[ $fail = 0 ] && echo "crypto-moved: ok"
exit $fail
