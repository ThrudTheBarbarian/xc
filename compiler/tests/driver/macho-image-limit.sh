#!/bin/bash
# macho-image-limit.sh — an arm64 macOS executable whose code and global data
# reach too close to the shared library region (mapped at 6 GB, the image at
# 4 GB) cannot start: dyld fails to map the cache once the image is slid
# (#1390). The link refuses it instead, naming the limit. Just under it (1.9 GB
# of globals) builds and runs; just over (2.1 GB, in two arrays: the limit is
# on the image, not on one global) is refused with the message. Both compilers.
#
#   bash tests/driver/macho-image-limit.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || { echo "macho-image-limit: arm64 macOS only, nothing to check"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
cat > "$W/under.xc" <<'XC'
#import "Stdio.xc"
u8 big[1900000000];
i32 main(void)
    {
    big[0] = (u8)1;
    big[1899999999] = (u8)2;
    Stdio.printf("%u %u\n", (u32)big[0], (u32)big[1899999999]);
    return 0;
    }
XC
cat > "$W/over.xc" <<'XC'
#import "Stdio.xc"
u8 a[1050000000];
u8 b[1050000000];
i32 main(void) { a[0] = (u8)1; b[0] = (u8)2; Stdio.printf("%u\n", (u32)(a[0] + b[0])); return 0; }
XC
for C in xcc-xc xcc; do
    XC=bin/osx/$C
    [ -x "$XC" ] || continue
    if ! "$XC" -q -H . -O2 -o "$W/under" "$W/under.xc" > "$W/b" 2>&1; then
        echo "FAIL macho-image-limit ($C): 1.9 GB of globals is refused: $(head -c 300 "$W/b")"; fail=1
    else
        got=$("$W/under" 2>&1)
        [ "$got" = "1 2" ] || { echo "FAIL macho-image-limit ($C): 1.9 GB of globals built but printed '$(echo "$got" | head -c 200)'"; fail=1; }
    fi
    rm -f "$W/over"
    if "$XC" -q -H . -O2 -o "$W/over" "$W/over.xc" > "$W/b" 2>&1; then
        echo "FAIL macho-image-limit ($C): 2.1 GB of globals was built"; fail=1
    elif ! grep -q "too close to the shared library region" "$W/b"; then
        echo "FAIL macho-image-limit ($C): refused, but not for the image's end: $(head -c 300 "$W/b")"; fail=1
    elif [ -e "$W/over" ]; then
        echo "FAIL macho-image-limit ($C): refused, but the executable was written anyway"; fail=1
    else
        echo "ok: $C"
    fi
done
[ $fail -eq 0 ] && echo "macho-image-limit: ok"
exit $fail
