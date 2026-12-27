#!/bin/bash
# spirv-f64-maths.sh — an xc loop the compiler makes a par block by itself,
# which takes sin and cos of doubles, gets no Vulkan kernel (#1994).
# GLSL.std.450's Sin and Cos take 16- and 32-bit floats only: the module was
# invalid, and Mesa's radeon driver crashed compiling it, ending the
# program. A float loop beside it still gets its kernel. Every kernel the
# program carries is checked with spirv-val; on an x86-64 Linux host the
# program also runs under the default par style. Built with -fno-par-fuse,
# so each loop is a block of its own. Skipped without spirv-val.
#
#   bash tests/par/spirv-f64-maths.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v spirv-val > /dev/null 2>&1 || { echo "--- spirv-f64-maths: skipped (no spirv-val) ---"; exit 0; }
# The program is built for x86-64: from macOS or an x86-64 Linux host.
case "$(uname -s)-$(uname -m)" in
    Darwin-*|Linux-x86_64) ;;
    *) echo "--- spirv-f64-maths: skipped (host) ---"; exit 0 ;;
esac
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
WANT="91 17180065792"
cat > "$W/mix.xc" <<'XC'
#import "Stdio.xc"
#import "Math.xc"
#define SIZE (256 * 1024)
float soft[SIZE];
i32 main(void)
{
    u32 high = (u32)0;
    for (u32 i in 0..SIZE)
        {
        double x = (double)i / 4096.0;
        if (Math.sin(x) * Math.cos(x * 0.5) > 0.25)
            high = high + (u32)1;
        }
    for (u32 i in 0..SIZE)
        soft[i] = (float)i * 0.5f + 1.0f;
    double s = 0.0;
    for (u32 i in 0..SIZE)
        s = s + (double)soft[i];
    Stdio.printf("%lu %.0f\n", (high + (u32)500) / (u32)1000, s);
    return 0;
}
XC
"$XC" -q -O2 -A x86_64 -H . -fno-par-fuse -o "$W/mix" "$W/mix.xc" > "$W/b" 2>&1 || { echo "FAIL spirv-f64-maths: does not build"; head -3 "$W/b"; exit 1; }
mkdir -p "$W/spv"
n=$(python3 - "$W/mix" "$W/spv" <<'PY'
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
[ "${n:-0}" -ge 1 ] || { echo "  FAIL: the program carries no SPIR-V kernel; the float loop should have one"; fail=1; }
for f in "$W"/spv/*.spv; do
    [ -f "$f" ] || continue
    if spirv-val "$f" > "$W/v" 2>&1; then echo "  ok: $(basename "$f") is valid SPIR-V"
    else echo "  FAIL: $(basename "$f"): $(head -1 "$W/v")"; fail=1; fi
done
if [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ]; then
    got=$("$W/mix" 2>&1); rc=$?
    [ "$got" = "$WANT" ] && echo "  ok: runs under the default par style" || { echo "  FAIL: gives '$got' (exit $rc)"; fail=1; }
fi
echo "--- spirv-f64-maths: $([ $fail = 0 ] && echo pass || echo FAIL) ---"
exit $fail
