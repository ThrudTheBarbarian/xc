#!/bin/bash
# spirv-bool-bitcast.sh — a par kernel that turns a bool into a byte is valid
# SPIR-V. An (i8) of a comparison is the IR's Bitcast of a Bool, which the
# SPIR-V generator wrote as an OpBitcast of an OpTypeBool, invalid (a bool has
# no bits); RADV's compiler crashed on it, so the program died on an AMD GPU
# (a par fuzzer seed). It is OpSelect of 1 and 0 now. Every kernel the program
# carries is checked with spirv-val; on an x86-64 Linux host the program also
# runs under the default par style and must match its serial run.
# Skipped without spirv-val.
#
#   bash tests/par/spirv-bool-bitcast.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v spirv-val > /dev/null 2>&1 || { echo "--- spirv-bool-bitcast: skipped (no spirv-val) ---"; exit 0; }
case "$(uname -s)-$(uname -m)" in
    Darwin-*|Linux-x86_64) ;;
    *) echo "--- spirv-bool-bitcast: skipped (host) ---"; exit 0 ;;
esac
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
SRC=tests/par/spirv-bool-bitcast/boolbyte.xc
"$XC" -q -O2 -A x86_64 -H . -o "$W/bb" "$SRC" > "$W/b" 2>&1 || { echo "FAIL spirv-bool-bitcast: does not build"; head -3 "$W/b"; exit 1; }
mkdir -p "$W/spv"
n=$(python3 - "$W/bb" "$W/spv" <<'PY'
import sys, re, struct
d = open(sys.argv[1], 'rb').read(); out = sys.argv[2]; n = 0
for m in re.finditer(rb'spirv=(\d+)', d):
    words = int(m.group(1))
    st = d.rfind(b'//', 0, m.start())
    if st < 0 or b'\0' in d[st:m.start()]: continue
    end = d.index(b'\0', m.start())
    at = ((end - st) + 4) & ~3
    blob = d[st + at: st + at + words * 4]
    if blob[:4] != struct.pack('<I', 0x07230203): continue
    open(f'{out}/{n}.spv', 'wb').write(blob); n += 1
print(n)
PY
)
[ "${n:-0}" -ge 1 ] || { echo "  FAIL: the program carries ${n:-0} SPIR-V kernels"; fail=1; }
for f in "$W"/spv/*.spv; do
    [ -f "$f" ] || continue
    if spirv-val "$f" > "$W/v" 2>&1; then echo "  ok: $(basename "$f") is valid SPIR-V"
    else echo "  FAIL: $(basename "$f"): $(head -1 "$W/v")"; fail=1; fi
done
if [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ]; then
    want=$(XC_PAR=cpu "$W/bb" 2>&1)
    got=$("$W/bb" 2>&1); rc=$?
    [ "$got" = "$want" ] && [ $rc = 0 ] && echo "  ok: runs under the default par style" || { echo "  FAIL: gives '$got' (exit $rc), serially '$want'"; fail=1; }
fi
echo "--- spirv-bool-bitcast: $([ $fail = 0 ] && echo pass || echo FAIL) ---"
exit $fail
