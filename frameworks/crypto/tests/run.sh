#!/bin/sh
# run.sh — build and run the Crypto framework's tests on the host.
#
#   tests/run.sh          the vector tests, then libCrypto and a client of it
#   tests/run.sh ct       the timing-independence tests
#
# XCC picks the compiler (default: xcc). Run from anywhere; the tests read
# their vectors relative to frameworks/crypto.
set -u
cd "$(dirname "$0")/.." || exit 2
XCC=${XCC:-xcc}
B=build/tests
mkdir -p "$B"
fails=0

build() {   # build NAME SRC [flags...]
    n=$1; s=$2; shift 2
    if ! "$XCC" -I src -I lib -I tests "$@" -o "$B/$n" "$s" > "$B/$n.log" 2>&1; then
        echo "FAIL $n: does not build"; sed 's/^/  /' "$B/$n.log" | head -40
        fails=$((fails + 1)); return 1
    fi
    if grep -q "warning" "$B/$n.log"; then
        echo "FAIL $n: builds with warnings"; sed 's/^/  /' "$B/$n.log" | head -40
        fails=$((fails + 1)); return 1
    fi
    return 0
}

if [ "${1:-}" = ct ]; then
    build ct_timing tests/ct/ct_timing.xc -O2 && { "$B/ct_timing" ${2:-} || fails=$((fails + 1)); }
    exit $((fails > 0))
fi

for t in tests/test_*.xc; do
    n=$(basename "$t" .xc)
    build "$n" "$t" -O2 && { "$B/$n" || fails=$((fails + 1)); }
done

# The framework as a library, and a program that links it with #use.
case "$(uname -s)" in Darwin) ext=.dylib ;; *) ext=.so ;; esac
if "$XCC" --emit-lib -I src -I lib -o "$B/libCrypto$ext" Crypto.xc > "$B/lib.log" 2>&1; then
    if build client tests/client.xc -L "$B"; then
        out=$("$B/client") && [ "$out" = "client ok" ] && echo "PASS client" || { echo "FAIL client: $out"; fails=$((fails + 1)); }
    fi
else
    echo "FAIL libCrypto: does not build"; sed 's/^/  /' "$B/lib.log" | head -40; fails=$((fails + 1))
fi

[ $fails -eq 0 ] && echo "crypto: all passed" || echo "crypto: $fails failed"
exit $((fails > 0))
