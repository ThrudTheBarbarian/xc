#!/bin/sh
# install.sh — build libUXKit for each target and install it in the third-party tree, so a program
# outside this tree is `xcc -A <target> app.xc` with `#use <UXKit>` and nothing else:
#
#     <3p>/uxkit/<target>/libUXKit-<major>-<minor>.<ext>   the library, under that name only
#     <3p>/uxkit/xc/UXAbi.xc, UXVersion.xc                 the version contract a client imports
#
# <3p> is the compiler's own third-party tree (below): /opt/xcc/<version>/3p for xcc 0.90 and
# later, the shared /opt/xcc/3p for earlier ones, or XCC_3P if set.  The library for a target is the toolkit with that target's driver
# (UXPlatform):
#
#     arm64    AppKit, with its Objective-C shim (libUXAppKit.m) built here and bundled in
#     win64    Win32: NOT installed for now.  A win64 program cannot share its runtime with an xc
#              DLL yet, so xcc refuses a program that links one; a library that can only be
#              refused is not shipped.  A win64 program builds UXKit from its sources instead
#              (-I <uxkit sources>, #import "UXKit.xc").  UX_WIN64_LIB=1 still builds the DLL, for
#              UXKit's own tests, and only into an explicit XCC_3P, never the compiler's own tree
#     x86_64   GTK 4 on Linux: the C shim libUXGtk.so is built on a Linux machine (here, or
#              UX_LINUX_HOST from build.env, by tools/build_libuxgtk.sh) and installed beside
#              libUXKit.so, which names it, libgtk-4 and libGL as its dependencies
#     arm64-linux  GTK 4 on 64-bit Linux on ARM (the Raspberry Pi 5): as x86_64, with libUXGtk.so
#              built on UX_PI_HOST (an arm64 Linux machine with libgtk-4-dev); skipped without one.
#              Installed in <3p>/uxkit/linux-arm64, the target's platform folder, which xcc searches
#              before the arch's (arm64 is the Mac's)
#     wasm32   the web: libUXKit.wasm and its .json, with the page scripts a web app ships beside
#              them (ux_web_browser.js, ux_web_page.js)
#     ios-sim  UIKit, with its shim bundled in, against the simulator's SDK
#     android  Android: libUXKit.so needs the NDK-built shim libUXAndroid.so (installed beside it)
#              and the bridge's classes.dex, which the APK carries too, with manifest-fragment.xml
#              (the file provider UXWorkspace.openFile shares through) for --manifest-fragment
#
# The library is BUILT under its versioned name, so the name a client records (the install name on
# macOS, the SONAME on Linux and Android, the DLL name on Windows) carries major.minor, and there is
# no unversioned libUXKit.<ext> beside it.  A client built against an older minor then looks for a
# name that is not there and is refused at load, instead of running on a stale layout; `#use <UXKit>`
# finds lib<name>-<maj>-<min>.<ext> when there is no unversioned file.  An older minor's files and an
# unversioned name left by an earlier install are removed, so that lookup cannot pick them.  The web
# (wasm32) is the exception: its loader fetches the library by the module's unversioned name.
#
# arm9 (GEM) is built and deployed by `make libUXKit.so ARCH=arm9`, which needs the GEM loader
# checkout.  Usage: sh install.sh [target ...]   (default: arm64 x86_64 wasm32 ios-sim android)
set -e
here=$(cd "$(dirname "$0")" && pwd)
# The library is what UXKit.xc imports: refuse to build one that leaves a public file out, for any target.
sh "$here/check_library_exports.sh" || exit 1
xcc=${XCC:-xcc}
home=$(cd "$(dirname "$(command -v "$xcc")")/.." && pwd)
# The compiler's own third-party tree: XCC_3P, else what `xcc --print-3p-dir` names (0.90 on:
# <prefix>/3p), else the shared tree beside the install (0.89 and earlier, which lack the option).
tp=${XCC_3P:-}
[ -n "$tp" ] || tp=$("$xcc" --print-3p-dir 2>/dev/null) || tp=$home/../3p
dest=$tp/uxkit
maj=$(sed -n 's/^#define UXK_MAJOR[[:space:]]*//p' "$here/UXVersion.xc")
min=$(sed -n 's/^#define UXK_MINOR[[:space:]]*//p' "$here/UXVersion.xc")
targets=${*:-arm64 x86_64 wasm32 ios-sim android}
lib=libUXKit-$maj-$min
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$dest/xc"
cp "$here/UXAbi.xc" "$here/UXVersion.xc" "$dest/xc/"
# The GL calls a client may make (bug 638): declarations only, so #import "UXGL.xc" compiles and the
# client links GL itself.
cp "$here/UXGLProtos.xc" "$dest/xc/UXGL.xc"

for t in $targets; do
  d=$t
  [ "$t" = arm64-linux ] && d=linux-arm64 # the folder xcc searches for -A arm64-linux
  case $t in
    arm64)
      cc -fobjc-arc -fno-objc-msgsend-selector-stubs -O2 -c "$here/libUXAppKit.m" -o "$work/uxappkit.o"
      ar rcs "$work/libUXAppKitShim.a" "$work/uxappkit.o"
      "$xcc" -A arm64 --emit-lib -I "$here" "$here/UXKit.xc" -o "$work/$lib.dylib" -Wl,"$work/libUXAppKitShim.a"
      ext=dylib ;;
    win64)
      if [ "${UX_WIN64_LIB:-}" != 1 ] || [ -z "${XCC_3P:-}" ]; then
        # A library that can only be refused is not installed; nor is one an earlier install left.
        for old in "$dest/$d"/libUXKit*.dll; do
          if [ -e "$old" ]; then rm -f "$old"; echo "install: removed $old"; fi
        done
        echo "install: win64 not installed: a win64 program cannot share its runtime with an xc DLL yet,"
        echo "         so xcc refuses one that links libUXKit.  Build UXKit from its sources instead:"
        echo "         xcc -A win64 -I <uxkit sources> app.xc -o app.exe, with #import \"UXKit.xc\"."
        [ "${UX_WIN64_LIB:-}" = 1 ] && echo "         (UX_WIN64_LIB=1 builds it only into an explicit XCC_3P, for UXKit's tests.)"
        continue
      fi
      "$xcc" -A win64 --emit-lib -I "$here" "$here/UXKit.xc" -o "$work/$lib.dll"
      ext=dll ;;
    x86_64)
      sh "$here/tools/build_libuxgtk.sh" "$work/linux" --with-link-inputs >/dev/null || { echo "install: no Linux machine for the GTK shim; skipped $t"; continue; }
      "$xcc" -A x86_64 --emit-lib -I "$here" "$here/UXKit.xc" -o "$work/$lib.so" -L "$work/linux" -lUXGtk -lgtk-4 -lGL
      mkdir -p "$dest/$t"
      cp "$work/linux/libUXGtk.so" "$dest/$t/"
      ext=so ;;
    arm64-linux)
      [ -n "${UX_PI_HOST:-}" ] && UX_LINUX_HOST=$UX_PI_HOST sh "$here/tools/build_libuxgtk.sh" "$work/pi" --with-link-inputs >/dev/null \
          || { echo "install: no UX_PI_HOST for the arm64 GTK shim; skipped $t"; continue; }
      "$xcc" -A arm64-linux --emit-lib -I "$here" "$here/UXKit.xc" -o "$work/$lib.so" -L "$work/pi" -lUXGtk -lgtk-4 -lGL
      mkdir -p "$dest/$d"
      cp "$work/pi/libUXGtk.so" "$dest/$d/"
      ext=so ;;
    wasm32)
      "$xcc" -A wasm32 --emit-lib -I "$here" "$here/UXKit.xc" -o "$work/$lib.wasm"
      mkdir -p "$dest/$t"
      cp "$work/$lib.json" "$here/ux_web_browser.js" "$here/ux_web_page.js" "$dest/$t/"
      ext=wasm ;;
    ios-sim)
      sdk=$(xcrun --sdk iphonesimulator --show-sdk-path 2>/dev/null) || { echo "install: no iOS simulator SDK; skipped $t"; continue; }
      xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
          -O2 -c "$here/libUXIos.m" -o "$work/uxios.o"
      ar rcs "$work/libUXIosShim.a" "$work/uxios.o"
      SDKROOT=$sdk "$xcc" -A ios-sim --emit-lib -I "$here" "$here/UXKit.xc" -o "$work/$lib.dylib" -Wl,"$work/libUXIosShim.a"
      ext=dylib ;;
    android)
      ndk=$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/ndk/*/toolchains/llvm/prebuilt/*/bin 2>/dev/null | sort -V | tail -1)
      [ -n "$ndk" ] || { echo "install: no Android NDK; skipped $t"; continue; }
      "$ndk/aarch64-linux-android26-clang" -shared -fPIC -O2 -Wl,-soname,libUXAndroid.so "$here/libUXAndroid.c" \
          -llog -landroid -o "$work/libUXAndroid.so"
      "$xcc" -A android --emit-lib -I "$here" "$here/UXKit.xc" --needed libUXAndroid.so -o "$work/$lib.so"
      mkdir -p "$dest/$t"
      cp "$work/libUXAndroid.so" "$here/tools/android/classes.dex" "$here/tools/android/manifest-fragment.xml" "$dest/$t/"
      ext=so ;;
    *) echo "install: no recipe for $t yet"; continue ;;
  esac
  # every public class is in this target's library, not only in some targets' (a driver's import)
  sh "$here/check_library_exports.sh" --lib "$work/$lib.$ext" >/dev/null || {
    sh "$here/check_library_exports.sh" --lib "$work/$lib.$ext" | grep -v '^==\|note:'; exit 1; }
  mkdir -p "$dest/$d"
  # no unversioned name, and no other minor's library, for #use <UXKit> to find
  for old in "$dest/$d/libUXKit.$ext" "$dest/$d/libUXKit.json" "$dest/$d"/libUXKit-*."$ext" "$dest/$d"/libUXKit-*.json; do
    case $old in "$dest/$d/$lib".*) continue ;; esac
    [ -e "$old" ] || [ -L "$old" ] || continue
    rm -f "$old"
  done
  cp "$work/$lib.$ext" "$dest/$d/$lib.$ext"
  if [ "$t" = wasm32 ]; then
    # The web loader fetches lib<module>.wasm and .json by the module's unversioned name, which is
    # what the app imports, so the web keeps those names too.  A web app ships its library beside
    # its page, so there is no shared copy for a stale page to pick up.
    ln -sf "$lib.wasm" "$dest/$d/libUXKit.wasm"
    ln -sf "$lib.json" "$dest/$d/libUXKit.json"
  fi
  echo "installed: $dest/$d/$lib.$ext"
done
echo "done. a client:  #use <UXKit>, then new UXApplication(), a delegate and run()"
