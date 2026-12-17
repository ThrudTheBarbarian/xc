#!/bin/bash
# run.sh — the cross-module (.so) bound-method test.
#
# The win64 leg (first, below) needs only wine and runs whether or not the
# loader tree is there.
#
# NOT part of `make corpus`: it needs the XTOS loader tree and rebuilds the
# hosttest kernel (the loader resolves DT_NEEDED from the romfs, so the library
# has to be baked in). Run it by hand after touching bound methods, weak refs,
# the object header, or the .xtc.iface serializer.
#
# It is the ONLY test that exercises a `^` crossing a module boundary, and every
# bug it covers was invisible to the single-module corpus:
#
#   1. A widened `^` stored by the LIBRARY: the IR guard compares the code word
#      against __bm_tramp_<sig>, but each module has its OWN copy and the loader
#      binds a defined symbol locally (no interposition). The compare failed, the
#      library took the app's FUNCTION POINTER for an object, and wrote the weak
#      chain head into .text.  -> DATA-ABORT (DFAR held an ARM branch encoding).
#   2. `$imported_constants` leaked into the library's public interface, so ANY
#      client importing an xtc library failed to compile.
#   3. `^` types didn't round-trip through .xtc.iface — the imported parameter
#      decoded as VOID, so the caller emitted no trampoline and the `^` crossed
#      with a ZERO code word.  -> PREFETCH-ABORT at PC=0.
#   4. The weak lazy-link gate asked "does MY module use weak?". A library can
#      register a weak ref to an APP object; the app, using no weak refs itself,
#      freed it without zeroing the library's slot.  -> silent dangle.
# The arm9 leg builds its kernels in a PRIVATE copy of the loader's build dir
# (XTC_ARM9_SYSROOT) with a private romfs overlay, both in a temporary dir
# removed on exit, so it can run beside `make corpus` or another copy of
# itself: the shared tree is only read. Sharing one build dir means a `make`
# relinking libc.so while another packs it into a romfs embeds a TORN FILE
# (that is what cost the dropbear/svr_opts night), and relinking the shared
# kernel took its .elf away for the seconds of the link, failing every arm9
# fixture of a running sweep with "kernel/libc absent".
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
cd "$(dirname "$0")/../.."
# win64 refuses a program that links an xc library until it shares one
# runtime with it (#1642); this test checks the DLL mechanics, so it lets
# them through, as stdstate.sh does. Its win64 leg was refused since #1660.
export XCC_INTERNAL_TEST_WIN64_TWO_RUNTIMES=1

# ── win64: the same pairs as DLLs, under wine ──────────────────────────────
# Every pair below except the bound-method one (bmlib imports libGEM, an arm9
# C library): two independent libraries and a protocol from each, the
# conformance downcast of a client class, and the prelude protocols. Each
# compiler builds the libraries and the programs, the two compilers' DLLs and
# programs are compared byte for byte, and every program runs under wine with
# the crash dialog off.
if command -v wine >/dev/null 2>&1; then
  W=$(mktemp -d); WROOT=$PWD
  wfail=0
  wine_run() { ( cd "$1" && WINEDLLOVERRIDES="winedbg.exe=d" WINEDEBUG=-all wine "./$2" 2>/dev/null | tr -d '\r' ); }
  wine_pair() {  # <want> <client> <source:Name>... — build with both compilers, compare, run
    local want=$1 app=$2 c l got; shift 2
    for c in xcc xcc-xc; do
      mkdir -p "$W/$c"
      for l in "$@"; do
        ( cd "$W/$c" && "$WROOT/bin/$XC_PLAT/$c" -A win64 -H "$WROOT" -q --emit-lib \
            -o "lib${l#*:}.dll" "$WROOT/tests/crossmod/${l%%:*}.xc" ) || { echo "FAIL  win64: $c could not build lib${l#*:}.dll"; wfail=1; return; }
      done
      ( cd "$W/$c" && "$WROOT/bin/$XC_PLAT/$c" -A win64 -H "$WROOT" -q -L . -o "$app" \
          "$WROOT/tests/crossmod/$app.xc" ) || { echo "FAIL  win64: $c could not build $app"; wfail=1; return; }
      got=$(wine_run "$W/$c" "$app")
      [ "$got" = "$want" ] || { echo "FAIL  win64 ($c): $app"; echo "$got" | head -5; wfail=1; }
    done
    for l in "$@"; do
      cmp -s "$W/xcc/lib${l#*:}.dll" "$W/xcc-xc/lib${l#*:}.dll" || { echo "FAIL  win64: the two compilers' lib${l#*:}.dll differ"; wfail=1; }
    done
    cmp -s "$W/xcc/$app" "$W/xcc-xc/$app" || { echo "FAIL  win64: the two compilers' $app differs"; wfail=1; }
  }
  wine_pair "$(cat tests/crossmod/twolibs.expected.out)" twolibs blib:blib clib:clib
  wine_pair "$(cat tests/crossmod/dc.expected.out)" dcclient dclib:dclib
  wine_pair $'own=2\nlib-hash=77\nlib-cmp=1\nlib-obj=1\nlib-bound=77\nlib-len=5\napp-hash=22\napp-cmp=0\napp-obj=0' protoclient protolib:ProtoLib
  wine_pair $'own=2\nlib-hash=99\nlib-cmp=1\nlib-obj=1\nlib-bound=99\napp-hash=99\napp-box=99' protosub protolib:ProtoLib
  rm -rf "$W"
  [ $wfail = 0 ] && echo "PASS  win64: two libraries, conformance downcast and prelude protocols across DLLs (under wine)"
  [ $wfail = 0 ] || exit 1
else
  echo "SKIP  win64: no wine"
fi

# ── arm9: the pairs as .so files on the XTOS loader, under qemu ─────────────
# Needs arm-none-eabi-gcc, qemu-system-arm and the loader tree (XTC_ARM9_SYSROOT
# names its build dir). A host without them SKIPs, and says so; a host with
# them FAILs when the kernel does not build or a case does not run. (An exit 0
# with SKIP when the kernel was missing hid a kernel that no longer linked for
# two days.)
SR="${XTC_ARM9_SYSROOT:-}"
LOADER=""; [ -n "$SR" ] && LOADER="$(dirname "$SR")"
missing=""
command -v arm-none-eabi-gcc >/dev/null 2>&1 || missing="$missing arm-none-eabi-gcc"
command -v qemu-system-arm >/dev/null 2>&1 || missing="$missing qemu-system-arm"
{ [ -n "$LOADER" ] && [ -f "$LOADER/Makefile" ]; } || missing="$missing the loader tree (XTC_ARM9_SYSROOT=${SR:-unset})"
if [ -n "$missing" ]; then
  echo "SKIP  arm9: this host is not provisioned (no$missing): the arm9 cross-module cases did NOT run"
  exit 0
fi

# The loader finds DT_NEEDED libraries in the romfs (/Library/), so each case
# bakes its libraries into a kernel. That kernel is built in a PRIVATE copy of
# the loader's build dir, with a private romfs overlay, both removed on exit
# however the script ends: the shared tree is only read. (Relinking in the
# shared build dir took its .elf away for the seconds of the link, failing
# every arm9 fixture of a sweep running beside it, and a failed case left its
# library in the shared overlay.) The copy keeps the timestamps, so only the
# romfs and the kernel are made again; on APFS it is a clone.
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PB="$TMP/build"; OV="$TMP/overlay"
if [ -d "$SR" ]; then
  cp -Rpc "$SR" "$PB" 2>/dev/null || { rm -rf "$PB"; cp -Rp "$SR" "$PB"; }
else
  mkdir -p "$PB"
fi
mkdir -p "$OV/Library"
[ -d "$LOADER/romfs-overlay" ] && cp -Rp "$LOADER/romfs-overlay/." "$OV/"
rm -f "$OV/Library/libbmlib.so" "$OV/Library/libblib.so" "$OV/Library/libclib.so" \
      "$OV/Library/libdclib.so" "$OV/Library/libProtoLib.so"

# The kernel with these libraries (only) of this script's in /Library.
kernel() {
  rm -f "$OV/Library/libbmlib.so" "$OV/Library/libblib.so" "$OV/Library/libclib.so" \
        "$OV/Library/libdclib.so" "$OV/Library/libProtoLib.so"
  cp "$@" "$OV/Library/"
  if ! make -C "$LOADER" hosttest BUILD="$PB" ROMFS_OVERLAY="$OV" > "$TMP/make.log" 2>&1 \
     || [ ! -f "$PB/freertos-hosttest.elf" ]; then
    echo "FAIL  arm9: the hosttest kernel does not build (make -C $LOADER hosttest)"
    tail -20 "$TMP/make.log"
    exit 1
  fi
}

# Build one arm9 .so with each compiler, each into its own dir (where its own
# libraries are found), and require the two images byte for byte the same, as
# the win64 leg does. The runs below use the reference's ($TMP/xcc).
build() {  # build <name.so> <source> [flags...]
  local out=$1 src=$2 c; shift 2
  for c in xcc xcc-xc; do
    mkdir -p "$TMP/$c"
    bin/$XC_PLAT/$c -A arm9 -L "$SR" -L "$TMP/$c" "$@" -o "$TMP/$c/$out" "$src" -q 2>"$TMP/build.err" \
      || { echo "FAIL  arm9: $c could not build $out from $src"; grep -v 'BSP not found' "$TMP/build.err" | head -5; exit 1; }
  done
  cmp -s "$TMP/xcc/$out" "$TMP/xcc-xc/$out" || { echo "FAIL  arm9: the two compilers' $out differ"; exit 1; }
}

# Run one .so on the loader and return exactly the program's stdout (the
# kernel's own boot lines, the shell's banner and prompt dropped).
run_prog() {
  printf 'runhost %s\nexit\n' "$1" \
    | timeout 120 qemu-system-arm -M xilinx-zynq-a9 -display none -no-reboot -m 1024 \
        -chardev stdio,id=sh0 -semihosting-config enable=on,target=native,chardev=sh0 \
        -kernel "$PB/freertos-hosttest.elf" 2>/dev/null \
    | sed -e 's/^xtos\$ *//' \
    | sed -e '/XTOS shell/d' -e '/^bye$/d' -e '/^$/d' -e '/^\[random\] /d'
}

# check <name> <want> <got>: PASS, or FAIL with both.
check() {
  if [ "$3" = "$2" ]; then
    echo "PASS  $1"
  else
    echo "FAIL  $1"; echo "--- want:"; echo "$2"; echo "--- got:"; echo "$3"; exit 1
  fi
}

build libbmlib.so tests/crossmod/bmlib.xc --emit-lib
build client.so tests/crossmod/client.xc
kernel "$TMP/xcc/libbmlib.so"
# NB: no `echo __XB__` markers. A private romfs has no /bin/echo (the shared build/
# only had one because other targets had populated it), and the markers then silently
# produced NO output at all — which looked exactly like the program failing.
# The program's output runs from the prompt after `runhost` to the `bye` on exit.
check "cross-module bound methods" "$(cat tests/crossmod/expected.out)" "$(run_prog "$TMP/xcc/client.so")"

# ── Two INDEPENDENT libraries, and a class conforming to a protocol from each ──
# The case a flat program-global vtable slot cannot express: both number their
# protocols from the same base, because neither can know the other exists.
build libblib.so tests/crossmod/blib.xc --emit-lib
build libclib.so tests/crossmod/clib.xc --emit-lib
build twolibs.so tests/crossmod/twolibs.xc
kernel "$TMP/xcc/libblib.so" "$TMP/xcc/libclib.so"
check "two independent libraries (protocol itable)" "$(cat tests/crossmod/twolibs.expected.out)" "$(run_prog "$TMP/xcc/twolibs.so")"

# ── #9 conformance downcast across a .so: the library downcasts a CLIENT class it
# never saw to an imported protocol (the nib-loader shape). The id comes from the
# protocol name, so a client Widget<Pingable> is recognised; a non-vtable Plain is
# safely rejected (not crashed).
build libdclib.so tests/crossmod/dclib.xc --emit-lib
build dcclient.so tests/crossmod/dcclient.xc
kernel "$TMP/xcc/libdclib.so"
check "conformance downcast (Object* -> protocol) across a .so" "$(cat tests/crossmod/dc.expected.out)" "$(run_prog "$TMP/xcc/dcclient.so")"

# ── The prelude protocols, Object and String across a .so: the library calls
# them on objects its client made (protocols.sh runs the same pair on arm64,
# wasm32 and x86_64). arm9 has always dispatched a protocol through the itable;
# what this checks there is the client adopting the library's slots for the
# prelude classes, without which `a.equals(b)` on an `Object*` called 0.
build libProtoLib.so tests/crossmod/protolib.xc --emit-lib
build protoclient.so tests/crossmod/protoclient.xc
build protosub.so tests/crossmod/protosub.xc
kernel "$TMP/xcc/libProtoLib.so"
check "prelude protocols, Object and String across a .so (client)" \
  $'own=2\nlib-hash=77\nlib-cmp=1\nlib-obj=1\nlib-bound=77\nlib-len=5\napp-hash=22\napp-cmp=0\napp-obj=0' "$(run_prog "$TMP/xcc/protoclient.so")"
check "prelude protocols, Object and String across a .so (subclass)" \
  $'own=2\nlib-hash=99\nlib-cmp=1\nlib-obj=1\nlib-bound=99\napp-hash=99\napp-box=99' "$(run_prog "$TMP/xcc/protosub.so")"
