#!/bin/bash
# c-mixed-devirt.sh — a several-source build whose only xc file sits with C
# files compiles that file as a whole program (#1118): `once` calls a method
# nothing overrides, which a whole-program build calls directly (and folds),
# and an object that may be subclassed later calls through its vtable. A line
# with two xc files keeps the vtable call. arm64 macOS and x86-64 Linux.
#
#   bash tests/par/c-mixed-devirt.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
XC=${XC:-bin/osx/xcc-xc}
S=tests/par/c-mixed-devirt
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) dis() { otool -tV "$1" | awk '/^_once:/{f=1;next} /^_[A-Za-z]/{f=0} f'; }; IND='blr' ;;
    Linux-x86_64) dis() { objdump -d --no-show-raw-insn "$1" | awk '/^[0-9a-f]+ <once>:/{f=1;next} /^[0-9a-f]+ </{f=0} f'; }; IND='call +\*' ;;
    *) echo "--- c-mixed-devirt: skipped (not arm64 macOS or x86-64 Linux) ---"; exit 0 ;;
esac
want="130 260 21"
# One xc file and a C file: no call through a vtable in once.
timeout 600 "$XC" -q -O2 -H . -o "$W/one" $S/main.xc $S/lib.c || { echo "FAIL c-mixed-devirt: does not build"; exit 1; }
[ "$("$W/one")" = "$want" ] || { echo "FAIL c-mixed-devirt: wrong output"; exit 1; }
dis "$W/one" > "$W/one.s"
[ -s "$W/one.s" ] || { echo "FAIL c-mixed-devirt: no once in the program"; exit 1; }
grep -Eq "$IND" "$W/one.s" && { echo "FAIL c-mixed-devirt: once calls through a vtable"; head -12 "$W/one.s"; exit 1; }
# Two xc files and a C file: the vtable call stays (the test can see one).
timeout 600 "$XC" -q -O2 -H . -o "$W/two" $S/main.xc $S/other.xc $S/lib.c || { echo "FAIL c-mixed-devirt: two xc files do not build"; exit 1; }
[ "$("$W/two")" = "$want" ] || { echo "FAIL c-mixed-devirt: wrong output with two xc files"; exit 1; }
dis "$W/two" | grep -Eq "$IND" || { echo "FAIL c-mixed-devirt: with two xc files, once has no vtable call to see"; exit 1; }
echo "--- c-mixed-devirt: ok ---"
