#!/bin/sh
# Build + install the general TLS module as a first-class 3p shared library at
# /opt/xcc/3p/tls, per private:docs/Design/third-party-libraries.md. Client preamble is
# then flag-free:  #use <tls>  +  #import "TlsAbi.xc".
#
# ┌─ WORKS incl. VERIFIED TLS as of 2026-08-25 (#45 + #46) ─────────────────────┐
# │ Bundling a heavy C library (Mbed TLS) with globals into a self-host .dylib   │
# │ took three in-house-linker fixes: COMMON symbols get storage (122ed356), the │
# │ dylib writer binds GOT imports of system data globals like ___stack_chk_guard│
# │ (c905fbac), and the object merge 16-ALIGNS bundled __data so SIMD 16-byte     │
# │ literals (mbedtls's constant-time base64 bounds) load correctly (b55e8e82).   │
# │ Verified: `#use <tls>` completes a real VERIFY_REQUIRED handshake (full CA    │
# │ chain) to a live host through the installed libtls — no clang.                │
# └────────────────────────────────────────────────────────────────────────────┘
set -e
# Every library is installed as a NEW file (copy beside, then rename): macOS
# caches a dylib's code signature by inode and kills, with SIGKILL and no
# message, every program that loads one rewritten in place (2026-10-16).
cd "$(dirname "$0")"
HERE=$(pwd)
XCC=${XCC:-xcc}
DEST=${DEST:-/opt/xcc/3p/tls}
MB=${MBEDTLS_PREFIX:-/opt/homebrew/opt/mbedtls}
MBLIN="$HERE/mbedtls-linux"
# The file names carry major.minor, read from the one place the ABI symbol is.
MAJ=$(sed -n 's/^#define XTLS_MAJOR \([0-9]*\).*/\1/p' xc/TlsVersion.xc)
MIN=$(sed -n 's/^#define XTLS_MINOR \([0-9]*\).*/\1/p' xc/TlsVersion.xc)
# A library in a shared install (macOS, Linux, Windows) is built and installed
# under its ABI version, libtls-<major>-<minor>, which is then its install
# name, soname or DLL name: a program asks the loader for the version it was
# built against, and a library of another ABI does not answer to it. xcc's
# `#use <tls>` finds the versioned file. No unversioned name may stay beside
# it, or a program built against an older ABI would load this one through it.
# (iOS and Android libraries travel inside each app, built with it.)
unversioned() {
    if [ -e "$1" ] || [ -L "$1" ]; then rm -f "$1"; echo "removed: $1 (an unversioned name)"; fi
}
TMP=$(mktemp -d)

# TLS_PLATFORMS: the platforms to build, separated by spaces (arm64 x86_64
# win64 ios android linux-arm64), or every one when unset. A test that needs
# the library built by the compiler under test builds only its host's.
want() { [ -z "${TLS_PLATFORMS:-}" ] && return 0; case " $TLS_PLATFORMS " in *" $1 "*) return 0 ;; esac; return 1; }

mkdir -p "$DEST/xc"
cp xc/TlsVersion.xc xc/TlsAbi.xc "$DEST/xc/"

# ── arm64 (macOS): shim + brew static mbedtls, bundled into the dylib ──
if want arm64; then
mkdir -p "$DEST/arm64"
cc -c -O2 -I"$MB/include" tlsshim.c -o "$TMP/tlsshim-arm64.o"
ar rcs "$TMP/libtlsshim-arm64.a" "$TMP/tlsshim-arm64.o"
"$XCC" --emit-lib -A arm64 -I xc -o "$TMP/libtls-$MAJ-$MIN.dylib" xc/tls_lib.xc \
    -Wl,"$TMP/libtlsshim-arm64.a" \
    -Wl,"$MB/lib/libmbedtls.a" -Wl,"$MB/lib/libmbedx509.a" \
    -Wl,"$MB/lib/libmbedcrypto.a" -Wl,"$MB/lib/libtfpsacrypto.a"
cp "$TMP/libtls-$MAJ-$MIN.dylib" "$DEST/arm64/libtls-$MAJ-$MIN.dylib".new && mv -f "$DEST/arm64/libtls-$MAJ-$MIN.dylib".new "$DEST/arm64/libtls-$MAJ-$MIN.dylib"
unversioned "$DEST/arm64/libtls.dylib"
echo "installed: $DEST/arm64/libtls-$MAJ-$MIN.dylib"
fi

# ── x86_64 (Linux/musl): shim + vendored static musl mbedtls, if present ──
if want x86_64 && [ -f "$MBLIN/libmbedtls.a" ]; then
    mkdir -p "$DEST/x86_64"
    LINCC=${LINUX_CC:-/opt/homebrew/opt/llvm/bin/clang}
    SR=/opt/clang/linux/x86_64-linux-musl
    "$LINCC" --target=x86_64-linux-musl --sysroot="$SR" -c -O2 -I"$MB/include" \
        tlsshim.c -o "$TMP/tlsshim-musl.o"
    ar rcs "$TMP/libtlsshim-musl.a" "$TMP/tlsshim-musl.o"
    # x86_64 build (best-effort — for Linux xtc consumers; needs the musl
    # mbedtls + a working cross link, orthogonal to the macOS host, so a
    # failure here must not abort the arm64 + host install).
    if "$XCC" --emit-lib -A x86_64 -I xc -o "$TMP/libtls-$MAJ-$MIN.so" xc/tls_lib.xc \
           -Wl,"$TMP/libtlsshim-musl.a" \
           -Wl,"$MBLIN/libmbedtls.a" -Wl,"$MBLIN/libmbedx509.a" \
           -Wl,"$MBLIN/libmbedcrypto.a" -Wl,"$MBLIN/libtfpsacrypto.a"; then
        cp "$TMP/libtls-$MAJ-$MIN.so" "$DEST/x86_64/libtls-$MAJ-$MIN.so".new && mv -f "$DEST/x86_64/libtls-$MAJ-$MIN.so".new "$DEST/x86_64/libtls-$MAJ-$MIN.so"
        unversioned "$DEST/x86_64/libtls.so"
        echo "installed: $DEST/x86_64/libtls-$MAJ-$MIN.so"
    else
        echo "NOTE: x86_64 libtls build failed (Linux consumers) — arm64 + host OK"
    fi
else
    echo "NOTE: no musl Mbed TLS at $MBLIN — skipped x86_64 (arm64 installed)"
fi

# ── win64 (Windows): shim + vendored static mingw mbedtls, if present ──
# Windows keeps no symlinks, so the DLL is installed under the one name a
# program imports it by. The shim reads the Windows certificate store
# (xt_tls_client_new_system), which is how HttpTls verifies there.
MBWIN="$HERE/mbedtls-win64"
if want win64 && [ -f "$MBWIN/libmbedtls.a" ]; then
    WINCC=${WIN64_CC:-x86_64-w64-mingw32-gcc}
    WINAR=${WIN64_AR:-x86_64-w64-mingw32-ar}
    # mingw's own printf family (__USE_MINGW_ANSI_STDIO, its default) needs
    # its C runtime start-up, which an xc DLL does not have; the ucrt one is
    # what xc programs already call. The vendored Mbed TLS is built the same.
    # The win64 libraries' user configuration (threading over SRW locks):
    # the shim must see the same, or its view of Mbed TLS's structures differs.
    if "$WINCC" -c -O2 -D__USE_MINGW_ANSI_STDIO=0 -I"$HERE/win64" '-DTF_PSA_CRYPTO_USER_CONFIG_FILE="tls_win64_config.h"' \
           -I"$MB/include" tlsshim.c -o "$TMP/tlsshim-win64.o" \
       && "$WINAR" rcs "$TMP/libtlsshim-win64.a" "$TMP/tlsshim-win64.o" \
       && "$XCC" --emit-lib -A win64 -I xc -o "$TMP/libtls-$MAJ-$MIN.dll" xc/tls_lib.xc \
           -Wl,"$TMP/libtlsshim-win64.a" \
           -Wl,"$MBWIN/libmbedtls.a" -Wl,"$MBWIN/libmbedx509.a" \
           -Wl,"$MBWIN/libmbedcrypto.a" -Wl,"$MBWIN/libtfpsacrypto.a"; then
        mkdir -p "$DEST/win64"
        cp "$TMP/libtls-$MAJ-$MIN.dll" "$DEST/win64/libtls-$MAJ-$MIN.dll".new && mv -f "$DEST/win64/libtls-$MAJ-$MIN.dll".new "$DEST/win64/libtls-$MAJ-$MIN.dll"
        unversioned "$DEST/win64/libtls.dll"
        echo "installed: $DEST/win64/libtls-$MAJ-$MIN.dll"
    else
        echo "NOTE: win64 libtls build failed (Windows consumers) — arm64 + host OK"
    fi
else
    echo "NOTE: no mingw Mbed TLS at $MBWIN — skipped win64"
fi

# ── ios (arm64 device): shim via the iOS SDK + vendored static mbedtls ──
# A plain dylib an app embeds (Frameworks/ or beside its executable: that is
# where a par program's lazy loader, ParTls in ParRemote.xc, looks first).
MBIOS="$HERE/mbedtls-ios"
IOSSDK=$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)
if want ios && [ -f "$MBIOS/libmbedtls.a" ] && [ -n "$IOSSDK" ]; then
    if clang -isysroot "$IOSSDK" -target arm64-apple-ios15.0 -c -O2 -I"$MB/include" \
           tlsshim.c -o "$TMP/tlsshim-ios.o" \
       && ar rcs "$TMP/libtlsshim-ios.a" "$TMP/tlsshim-ios.o" \
       && mkdir -p "$TMP/ios" \
       && "$XCC" --emit-lib -A ios -I xc -o "$TMP/ios/libtls.dylib" xc/tls_lib.xc \
           -Wl,"$TMP/libtlsshim-ios.a" \
           -Wl,"$MBIOS/libmbedtls.a" -Wl,"$MBIOS/libmbedx509.a" \
           -Wl,"$MBIOS/libmbedcrypto.a" -Wl,"$MBIOS/libtfpsacrypto.a"; then
        mkdir -p "$DEST/ios"
        cp "$TMP/ios/libtls.dylib" "$DEST/ios/libtls.dylib".new && mv -f "$DEST/ios/libtls.dylib".new "$DEST/ios/libtls.dylib"
        echo "installed: $DEST/ios/libtls.dylib"
    else
        echo "NOTE: ios libtls build failed (iOS consumers) — the rest installed"
    fi
else
    echo "NOTE: no iOS Mbed TLS at $MBIOS or no iOS SDK — skipped ios"
fi

# ── android (arm64): shim via the NDK's clang + vendored static mbedtls ──
# The NDK is $ANDROID_NDK_HOME, else the newest one under the SDK, as the
# compiler finds it. Its compiler-rt builtins join the link: bionic exports
# none, and Mbed TLS's 128-bit division wants __udivti3. The library is a
# plain .so a program loads beside itself or from the APK (ParTls).
MBAND="$HERE/mbedtls-android"
NDK=${ANDROID_NDK_HOME:-}
if [ -z "$NDK" ]; then
    for root in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$HOME/Library/Android/sdk"; do
        [ -n "$root" ] && [ -d "$root/ndk" ] && NDK="$root/ndk/$(ls -1 "$root/ndk" | LC_ALL=C sort | tail -1)" && break
    done
fi
NDKBIN="$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin"
if want android && [ -f "$MBAND/libmbedtls.a" ] && [ -x "$NDKBIN/clang" ]; then
    RTB=$(ls "$NDK"/toolchains/llvm/prebuilt/darwin-x86_64/lib/clang/*/lib/linux/libclang_rt.builtins-aarch64-android.a 2>/dev/null | tail -1)
    if "$NDKBIN/clang" --target=aarch64-linux-android21 -c -O2 -fPIC -I"$MB/include" \
           tlsshim.c -o "$TMP/tlsshim-android.o" \
       && "$NDKBIN/llvm-ar" rcs "$TMP/libtlsshim-android.a" "$TMP/tlsshim-android.o" \
       && mkdir -p "$TMP/android" \
       && "$XCC" --emit-lib -A android -I xc -o "$TMP/android/libtls.so" xc/tls_lib.xc \
           -Wl,"$TMP/libtlsshim-android.a" \
           -Wl,"$MBAND/libmbedtls.a" -Wl,"$MBAND/libmbedx509.a" \
           -Wl,"$MBAND/libmbedcrypto.a" -Wl,"$RTB"; then
        mkdir -p "$DEST/android"
        cp "$TMP/android/libtls.so" "$DEST/android/libtls.so".new && mv -f "$DEST/android/libtls.so".new "$DEST/android/libtls.so"
        echo "installed: $DEST/android/libtls.so"
    else
        echo "NOTE: android libtls build failed (Android consumers) — the rest installed"
    fi
else
    echo "NOTE: no Android Mbed TLS at $MBAND or no NDK — skipped android"
fi

# Each library is linked under the name it is installed by, in its own
# directory: the name it is linked as is its soname (install name), which is
# what a program that links it asks the loader for.
# ── linux-arm64 (arm64 Linux, glibc): shim + vendored static mbedtls ──
# The shim is compiled ON an arm64 Linux machine ($XTC_LINUX_ARM64_HOST, over
# ssh, as tools/regen-runtimes.py builds rt-glibc.s there) against this
# script's Mbed TLS headers, so it sees the vendored libraries' structures.
# That machine's libgcc joins the link: Mbed TLS's 128-bit division wants
# __udivti3, which glibc does not export. Installed beside the x86_64 one,
# under the row's platform directory.
MBA64="$HERE/mbedtls-linux-arm64"
A64H=${XTC_LINUX_ARM64_HOST:-}
if want linux-arm64 && [ -f "$MBA64/libmbedtls.a" ] && [ -n "$A64H" ]; then
    RT=$(ssh -o BatchMode=yes "$A64H" 'mktemp -d') || RT=""
    if [ -n "$RT" ] \
       && tar cf - -C "$MB" include | ssh -o BatchMode=yes "$A64H" "tar xf - -C $RT" \
       && scp -q tlsshim.c tlsshim.h "$A64H:$RT/" \
       && ssh -o BatchMode=yes "$A64H" "cd $RT && gcc -c -O2 -fPIC -I include tlsshim.c -o tlsshim.o && ar rcs libtlsshim.a tlsshim.o && cp \"\$(gcc -print-libgcc-file-name)\" libgcc.a" \
       && scp -q "$A64H:$RT/libtlsshim.a" "$TMP/libtlsshim-linux-arm64.a" \
       && scp -q "$A64H:$RT/libgcc.a" "$TMP/libgcc-linux-arm64.a" \
       && mkdir -p "$TMP/linux-arm64" \
       && "$XCC" --emit-lib -A arm64-linux -I xc -o "$TMP/linux-arm64/libtls-$MAJ-$MIN.so" xc/tls_lib.xc \
           -Wl,"$TMP/libtlsshim-linux-arm64.a" \
           -Wl,"$MBA64/libmbedtls.a" -Wl,"$MBA64/libmbedx509.a" \
           -Wl,"$MBA64/libmbedcrypto.a" -Wl,"$MBA64/libtfpsacrypto.a" \
           -Wl,"$TMP/libgcc-linux-arm64.a"; then
        mkdir -p "$DEST/linux-arm64"
        cp "$TMP/linux-arm64/libtls-$MAJ-$MIN.so" "$DEST/linux-arm64/libtls-$MAJ-$MIN.so".new && mv -f "$DEST/linux-arm64/libtls-$MAJ-$MIN.so".new "$DEST/linux-arm64/libtls-$MAJ-$MIN.so"
        unversioned "$DEST/linux-arm64/libtls.so"
        echo "installed: $DEST/linux-arm64/libtls-$MAJ-$MIN.so"
    else
        echo "NOTE: linux-arm64 libtls build failed (arm64 Linux consumers) — the rest installed"
    fi
    [ -n "$RT" ] && ssh -o BatchMode=yes "$A64H" "rm -rf $RT"
else
    echo "NOTE: no arm64 Linux Mbed TLS at $MBA64 or no XTC_LINUX_ARM64_HOST — skipped linux-arm64"
fi

rm -rf "$TMP"
echo "done. client preamble:  #use <tls> ; #import \"TlsAbi.xc\" ; tls_require((i32)0)"
