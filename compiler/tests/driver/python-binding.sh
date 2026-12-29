#!/bin/bash
# python-binding.sh — xcc --emit-python (#774): a library and, beside it, a
# Python module that calls its exported C-ABI definitions through ctypes.
# tests/driver/python-binding/pylib.xc has integers, floats, bool, strings
# in and out, a function that throws (raised as RuntimeError with its
# message) and one taking an object, which is left out with a message;
# check.py imports the module and calls each; tensors.py passes tensors in
# and out through DLPack (with numpy too, where it is installed). Skipped
# without python3 and its ctypes module.
#
#   bash tests/driver/python-binding.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
python3 -c "import ctypes" > /dev/null 2>&1 \
    || { echo "python-binding: SKIP (no python3 with ctypes)"; exit 0; }
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
XC=${XC:-bin/$PLAT/xcc-xc}
D=tests/driver/python-binding
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
NO_COLOR=1 "$XC" -q -O2 -H . --emit-python -o "$W/libpylib.$EXT" $D/pylib.xc > "$W/b" 2>&1 \
    || { echo "FAIL python-binding: build"; head -5 "$W/b"; exit 1; }
grep -q "'count' is left out of pylib.py: its parameter 's' is a String\*" "$W/b" \
    || { echo "FAIL python-binding: no message for 'count': $(head -3 "$W/b")"; fail=1; }
[ -f "$W/pylib.py" ] || { echo "FAIL python-binding: no pylib.py"; exit 1; }
python3 $D/check.py "$W" > "$W/got" 2>&1
diff -u $D/expected.txt "$W/got" || { echo "FAIL python-binding: the calls"; fail=1; }
# Tensors through DLPack (#774): a ctypes producer, and numpy where it is
# installed.
python3 $D/tensors.py "$W" > "$W/tgot" 2>&1
cat $D/expected-tensors.txt > "$W/twant"
python3 -c "import numpy" > /dev/null 2>&1 && cat $D/expected-numpy.txt >> "$W/twant"
diff -u "$W/twant" "$W/tgot" || { echo "FAIL python-binding: the tensors"; fail=1; }
[ $fail = 0 ] && echo "python-binding: ok"
exit $fail
