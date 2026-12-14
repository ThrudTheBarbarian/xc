#!/bin/bash
# large-data.sh — global arrays over 2 GB on x86-64 Linux (#646): two 3 GB
# globals and an ordinary global declared after them, linked static and
# dynamic, and a 3 GB global arriving in an object file of its own. The large
# globals are laid after all other data in memory only (the file stays small)
# and reached through their GOT slots, so the ordinary global after them and
# each large one's last element are all in reach. Each image is built by both
# compilers in this tree and must be the same bytes, and must print the values
# stored. Only pages that are touched are ever backed, so this needs a few MB.
#
#   bash tests/driver/large-data.sh                         # on x86-64 Linux
#   XTC_X86_64_HOST=<linux host> bash tests/driver/large-data.sh   # from a Mac
cd "$(dirname "$0")/../.."
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d /tmp/large-data.XXXX)
trap 'rm -rf "$W"' EXIT
# Until the 4 GB refusal is lifted for x86-64 (this branch), the lowering is
# told to let such an array through.
export XC_LARGE_DATA_DEV=1
if [ "$PLAT" = linux ] && [ "$(uname -m)" = x86_64 ]; then RUN() { bash -c "$1"; }; HOST=""
elif [ -n "${XTC_X86_64_HOST:-}" ]; then RUN() { ssh "$XTC_X86_64_HOST" "$1"; }; HOST=$XTC_X86_64_HOST
    ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST" true 2>/dev/null \
        || { echo "large-data: skipped (cannot log in to $HOST)"; exit 0; }
else echo "large-data: skipped (no x86-64 Linux host)"; exit 0; fi
cat > "$W/two.xc" <<'EOF'
#import "Stdio.xc"
u8 first[3000000000];
u8 second[3000000000];
u64 after[4];
i32 main(void)
{
    first[0] = (u8)1;
    first[2999999999] = (u8)2;
    second[0] = (u8)3;
    second[2999999999] = (u8)4;
    after[3] = (u64)5;
    Stdio.printf("%u %u %u %u %llu\n", (u32)first[0], (u32)first[2999999999], (u32)second[0], (u32)second[2999999999], after[3]);
    return 0;
}
EOF
cat > "$W/big.xc" <<'EOF'
u8 first[3000000000];
i32 bigtouch(void)
{
    first[0] = (u8)1;
    first[2999999999] = (u8)2;
    return (i32)first[0] * (i32)10 + (i32)first[2999999999];
}
EOF
cat > "$W/main.xc" <<'EOF'
#import "Stdio.xc"
i32 bigtouch(void);
u64 after[4];
i32 main(void)
{
    after[3] = (u64)5;
    Stdio.printf("%d %llu\n", bigtouch(), after[3]);
    return 0;
}
EOF
rc=0
RD=""
if [ -n "$HOST" ]; then
    RD=$(ssh "$HOST" 'mktemp -d /tmp/xc-large.XXXXXX') || { echo "FAIL large-data: no scratch dir on $HOST"; exit 1; }
    trap 'rm -rf "$W"; ssh "$HOST" "rm -rf $RD" 2>/dev/null' EXIT
fi
# check NAME WANT IMAGE: the two compilers' images agree, and it prints WANT.
check() {
    local n="$1" want="$2" a="$W/$3.xcc-xc" b="$W/$3.xcc"
    if ! cmp -s "$a" "$b"; then echo "FAIL large-data $n: the two images differ"; rc=1; return; fi
    local r="$a"
    if [ -n "$HOST" ]; then scp -q "$a" "$HOST:$RD/$3" || { echo "FAIL large-data $n: the copy"; rc=1; return; }; r="$RD/$3"; fi
    local got; got=$(RUN "timeout 60 $r")
    if [ "$got" = "$want" ]; then echo "PASS large-data $n"; else echo "FAIL large-data $n: printed '$got', wanted '$want'"; rc=1; fi
}
for C in xcc-xc xcc; do
    X=bin/$PLAT/$C
    [ -x "$X" ] || { echo "FAIL large-data: no $X"; exit 1; }
    "$X" -q -H . -O2 -A x86_64 -static -o "$W/two-static.$C" "$W/two.xc" || rc=1
    "$X" -q -H . -O2 -A x86_64 -o "$W/two-dynamic.$C" "$W/two.xc" || rc=1
    "$X" -q -H . -O2 -A x86_64 -c -o "$W/big.$C.o" "$W/big.xc" || rc=1
    "$X" -q -H . -O2 -A x86_64 -c -o "$W/main.$C.o" "$W/main.xc" || rc=1
    "$X" -q -H . -O2 -A x86_64 -static -o "$W/objs.$C" "$W/main.$C.o" "$W/big.$C.o" || rc=1
done
check "two 3 GB globals, static" "1 2 3 4 5" two-static
check "two 3 GB globals, dynamic" "1 2 3 4 5" two-dynamic
check "a 3 GB global in an object" "12 5" objs
[ $rc = 0 ] && echo "--- large-data: pass ---"
exit $rc
