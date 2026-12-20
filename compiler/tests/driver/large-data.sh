#!/bin/bash
# large-data.sh — global arrays past what the code reaches directly (#646).
# They are laid after all other data, in memory only (the file stays small),
# and reached through their GOT slots, so an ordinary global declared after
# them and each large one's last element are all in reach. Each image is built
# by both compilers in this tree and must be the same bytes, and must print the
# values stored. Only pages that are touched are ever backed, so a run needs a
# few MB whatever the arrays' size. A 3 GB global with a three-element
# initialiser (#1509) builds in seconds, the initialiser stored at startup and
# the rest zero, where it used to fold a byte for every element and never
# finish.
#
#   A global of 1 GiB or more is large on every target with the path, so none
#   falls between the large threshold and the reach cap (#1739, #1519).
#   x86-64 Linux: two 3 GB globals and an ordinary one after them, linked
#     static and dynamic, a 3 GB global in an object of its own, a 3 GB global
#     with a three-element initialiser, and a 1.9 GB global (once refused:
#     under the old 2 GB threshold, over the 1.75 GB reach cap).
#   arm64 Linux: a 4.8 GB global and an ordinary one after it, and a 4.1 GB
#     global (once refused the same way at 4 GB / 3.75 GB).
#   Android (built only, no device needed): the 4.8 GB global, the two
#     compilers' images the same.
#   arm64 macOS (on a Mac): the image cannot hold such a global, so its pages
#     are mapped at start-up into an 8-byte cell. A 1.9 GB and a 4.8 GB
#     global; one in a library its client calls; a constructor in another
#     object that touches one, linked before and after it (the large globals'
#     constructors run first); and one too big to map, which stops start-up
#     with its message and status 70.
#
# Each leg runs natively on its own kind of Linux machine, or from a Mac on the
# host its variable names, and is skipped otherwise:
#
#   XTC_X86_64_HOST=<x86-64 Linux host> XTC_ARM64_LINUX_HOST=<arm64 Linux host> \
#       bash tests/driver/large-data.sh
cd "$(dirname "$0")/../.."
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d /tmp/large-data.XXXX)
trap 'rm -rf "$W"' EXIT
rc=0
ran=0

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
cat > "$W/big48.xc" <<'EOF'
#import "Stdio.xc"
u64 big[600000000];
u64 after[4];
i32 main(void)
{
    big[0] = (u64)1;
    big[599999999] = (u64)7;
    after[3] = (u64)9;
    Stdio.printf("%llu %llu %llu\n", big[0], big[599999999], after[3]);
    return 0;
}
EOF
cat > "$W/gap19.xc" <<'EOF'
#import "Stdio.xc"
u64 big[237500000];
u64 after[4];
i32 main(void)
{
    big[0] = (u64)1;
    big[237499999] = (u64)7;
    after[3] = (u64)9;
    Stdio.printf("%llu %llu %llu\n", big[0], big[237499999], after[3]);
    return 0;
}
EOF
cat > "$W/gap41.xc" <<'EOF'
#import "Stdio.xc"
u64 big[512500000];
u64 after[4];
i32 main(void)
{
    big[0] = (u64)1;
    big[512499999] = (u64)7;
    after[3] = (u64)9;
    Stdio.printf("%llu %llu %llu\n", big[0], big[512499999], after[3]);
    return 0;
}
EOF
cat > "$W/init.xc" <<'EOF'
#import "Stdio.xc"
u8 g[3000000000] = { 1, 2, 3 };
i32 main(void)
{
    Stdio.printf("%u %u %u\n", (u32)g[2], (u32)g[3], (u32)g[2999999999]);
    g[2999999999] = (u8)9;
    Stdio.printf("%u\n", (u32)g[2999999999]);
    return 0;
}
EOF

cat > "$W/A.xc" <<'EOF'
u64 big[600000000];
u64 touch(u64 v)
{
    big[599999999] = v;
    return big[599999999] + big[0];
}
EOF
cat > "$W/B.xc" <<'EOF'
#import "Stdio.xc"
u64 touch(u64 v);
u64 gB = touch((u64)42);
i32 main(void)
{
    Stdio.printf("%llu %llu\n", gB, touch((u64)7));
    return 0;
}
EOF
cat > "$W/LargeLib.xc" <<'EOF'
u64 big[600000000];
u64 gInit = (u64)5;
u64 poke(u64 v)
{
    big[0] = gInit;
    big[599999999] = v;
    return big[0] + big[599999999];
}
EOF
cat > "$W/client.xc" <<'EOF'
#import "Stdio.xc"
#import <LargeLib>
i32 main(void)
{
    Stdio.printf("%llu\n", poke((u64)37));
    return 0;
}
EOF
cat > "$W/huge.xc" <<'EOF'
#import "Stdio.xc"
struct S { u64 a[8192]; }
S huge[2000000000];
i32 main(void)
{
    huge[0].a[0] = (u64)1;
    Stdio.printf("%llu\n", huge[0].a[0]);
    return 0;
}
EOF

# host NATIVE-ARCH VAR: where a leg runs — "" for this machine, a host name,
# or "skip".
host() {
    local arch="$1" var="$2"
    if [ "$PLAT" = linux ] && [ "$(uname -m)" = "$arch" ]; then echo ""; return; fi
    local h="${!var:-}"
    if [ -z "$h" ]; then echo skip; return; fi
    if ! ssh -o BatchMode=yes -o ConnectTimeout=10 "$h" true 2>/dev/null; then echo skip; return; fi
    echo "$h"
}

# check HOST NAME WANT IMAGE: the two compilers' images agree, and on HOST the
# image prints WANT.
check() {
    local h="$1" n="$2" want="$3" a="$W/$4.xcc-xc" b="$W/$4.xcc" got rd
    if ! cmp -s "$a" "$b"; then echo "FAIL large-data $n: the two images differ"; rc=1; return; fi
    if [ -z "$h" ]; then
        got=$(timeout 60 "$a")
    else
        rd=$(ssh "$h" 'mktemp -d /tmp/xc-large.XXXXXX') || { echo "FAIL large-data $n: no scratch dir on $h"; rc=1; return; }
        scp -q "$a" "$h:$rd/$4" || { echo "FAIL large-data $n: the copy"; rc=1; return; }
        got=$(ssh "$h" "timeout 60 $rd/$4; rm -rf $rd")
    fi
    if [ "$got" = "$want" ]; then echo "PASS large-data $n"; else echo "FAIL large-data $n: printed '$got', wanted '$want'"; rc=1; fi
}

for C in xcc-xc xcc; do
    [ -x "bin/$PLAT/$C" ] || { echo "FAIL large-data: no bin/$PLAT/$C"; exit 1; }
done

H=$(host x86_64 XTC_X86_64_HOST)
if [ "$H" = skip ]; then
    echo "large-data: x86-64 Linux skipped (no host)"
else
    ran=1
    for C in xcc-xc xcc; do
        X=bin/$PLAT/$C
        "$X" -q -H . -O2 -A x86_64 -static -o "$W/two-static.$C" "$W/two.xc" || rc=1
        "$X" -q -H . -O2 -A x86_64 -o "$W/two-dynamic.$C" "$W/two.xc" || rc=1
        "$X" -q -H . -O2 -A x86_64 -c -o "$W/big.$C.o" "$W/big.xc" || rc=1
        "$X" -q -H . -O2 -A x86_64 -c -o "$W/main.$C.o" "$W/main.xc" || rc=1
        "$X" -q -H . -O2 -A x86_64 -static -o "$W/objs.$C" "$W/main.$C.o" "$W/big.$C.o" || rc=1
        "$X" -q -H . -O2 -A x86_64 -static -o "$W/gap19-static.$C" "$W/gap19.xc" || rc=1
        "$X" -q -H . -O2 -A x86_64 -o "$W/gap19-dynamic.$C" "$W/gap19.xc" || rc=1
        # A generous bound: the build takes a second or two, and the old fold
        # never finished.
        s0=$(date +%s)
        perl -e 'alarm shift; exec @ARGV' 120 "$X" -q -H . -O2 -A x86_64 -o "$W/init.$C" "$W/init.xc" || { echo "FAIL large-data: $C did not build the initialised 3 GB global"; rc=1; }
        s1=$(date +%s)
        [ $((s1 - s0)) -le 30 ] || { echo "FAIL large-data: $C took $((s1 - s0)) s for the initialised 3 GB global"; rc=1; }
    done
    check "$H" "x86-64: two 3 GB globals, static" "1 2 3 4 5" two-static
    check "$H" "x86-64: two 3 GB globals, dynamic" "1 2 3 4 5" two-dynamic
    check "$H" "x86-64: a 3 GB global in an object" "12 5" objs
    check "$H" "x86-64: an initialised 3 GB global" "$(printf '3 0 0\n9')" init
    check "$H" "x86-64: a 1.9 GB global, static" "1 7 9" gap19-static
    check "$H" "x86-64: a 1.9 GB global, dynamic" "1 7 9" gap19-dynamic
fi

H=$(host aarch64 XTC_ARM64_LINUX_HOST)
if [ "$H" = skip ]; then
    echo "large-data: arm64 Linux skipped (no host)"
else
    ran=1
    for C in xcc-xc xcc; do
        "bin/$PLAT/$C" -q -H . -O2 -A arm64-linux -o "$W/big48.$C" "$W/big48.xc" || rc=1
        "bin/$PLAT/$C" -q -H . -O2 -A arm64-linux -o "$W/gap41.$C" "$W/gap41.xc" || rc=1
    done
    check "$H" "arm64: a 4.8 GB global" "1 7 9" big48
    check "$H" "arm64: a 4.1 GB global" "1 7 9" gap41
fi

# arm64 macOS: here, on a Mac.
if [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ]; then
    ran=1
    for C in xcc-xc xcc; do
        X=bin/$PLAT/$C
        "$X" -q -H . -O2 -o "$W/m19.$C" "$W/gap19.xc" || rc=1
        "$X" -q -H . -O2 -o "$W/m48.$C" "$W/big48.xc" || rc=1
        "$X" -q -H . -O2 -c -o "$W/A.$C.o" "$W/A.xc" || rc=1
        "$X" -q -H . -O2 -c -o "$W/B.$C.o" "$W/B.xc" || rc=1
        "$X" -q -H . -O2 -o "$W/ab.$C" "$W/A.$C.o" "$W/B.$C.o" || rc=1
        "$X" -q -H . -O2 -o "$W/ba.$C" "$W/B.$C.o" "$W/A.$C.o" || rc=1
        "$X" -q -H . -O2 -o "$W/huge.$C" "$W/huge.xc" || rc=1
        mkdir -p "$W/lib.$C"
        "$X" -q -H . -O2 --emit-lib -o "$W/lib.$C/libLargeLib.dylib" "$W/LargeLib.xc" || rc=1
        "$X" -q -H . -O2 -L "$W/lib.$C" -o "$W/lib.$C/client" "$W/client.xc" || rc=1
        cp "$W/lib.$C/client" "$W/client.$C"
    done
    for n in m19 m48 ab ba huge; do
        codesign --verify "$W/$n.xcc-xc" 2>/dev/null || { echo "FAIL large-data macOS $n: codesign does not verify it"; rc=1; }
    done
    check "" "macOS: a 1.9 GB global" "1 7 9" m19
    check "" "macOS: a 4.8 GB global" "1 7 9" m48
    check "" "macOS: a constructor in an object linked after the global's" "42 7" ab
    check "" "macOS: a constructor in an object linked before the global's" "42 7" ba
    cmp -s "$W/lib.xcc-xc/libLargeLib.dylib" "$W/lib.xcc/libLargeLib.dylib" || { echo "FAIL large-data macOS: the two libraries differ"; rc=1; }
    got=$(cd "$W/lib.xcc-xc" && DYLD_LIBRARY_PATH=. timeout 60 ./client)
    [ "$got" = 42 ] && echo "PASS large-data macOS: a 4.8 GB global in a library" || { echo "FAIL large-data macOS library: printed '$got', wanted 42"; rc=1; }
    cmp -s "$W/huge.xcc-xc" "$W/huge.xcc" || { echo "FAIL large-data macOS huge: the two images differ"; rc=1; }
    got=$(timeout 60 "$W/huge.xcc-xc" 2>&1); st=$?
    if [ $st = 70 ] && [ "$got" = "xc: cannot reserve 131072000000000 bytes for the global 'huge'" ]; then
        echo "PASS large-data macOS: a global too big to map stops start-up"
    else echo "FAIL large-data macOS huge: status $st, printed '$got'"; rc=1; fi
fi

# Android: built here, no device; the two compilers' images must agree.
ran=1
for C in xcc-xc xcc; do
    "bin/$PLAT/$C" -q -H . -O2 -A android -o "$W/android48.$C" "$W/big48.xc" || { echo "FAIL large-data: $C did not build the 4.8 GB global for Android"; rc=1; }
done
if cmp -s "$W/android48.xcc-xc" "$W/android48.xcc"; then echo "PASS large-data android: a 4.8 GB global builds"; else echo "FAIL large-data android: the two images differ"; rc=1; fi

[ $ran = 1 ] && [ $rc = 0 ] && echo "--- large-data: pass ---"
exit $rc
