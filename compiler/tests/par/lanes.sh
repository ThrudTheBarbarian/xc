#!/bin/bash
# lanes.sh — a loop around a counted inner loop, in plain code, runs as SIMD
# lanes across its items on one thread (the escape-time vectoriser), and
# -Wpar-auto names its function. The loop's bound is a narrow literal, read as
# ZExt(Const), the shape that once kept such a loop scalar. Checked: the note
# under --par-style=cpu at -O2 for each vector width (arm64 4 lanes, x86-64 4,
# AVX2 8, AVX-512 16); no note at -O0, without -Wpar-auto, or for a loop that
# became a par block; and on this machine, the -O2 build prints what the -O0
# one does.
#
#   bash tests/par/lanes.sh                 # bin/<plat>/xcc-xc
#   XC=path/to/xcc bash tests/par/lanes.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 2
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
[ -x "$XC" ] || { echo "lanes: no compiler at $XC"; exit 2; }
W=$(mktemp -d "${TMPDIR:-/tmp}/lanes.XXXXXX")
trap 'rm -rf "${W:?}"' EXIT

cat > "$W/lanes.xc" <<'XC'
#import "Stdio.xc"
#import "Math.xc"
#define N 1000
float px[N];
float py[N];
float fx[N];
u32 force(void)
{
    u32 right = (u32)0;
    for (u32 i in 0..N)
    {
        float ax = 0.0f;
        for (u32 j in 0..N)
        {
            float dx = px[j] - px[i];
            float d2 = dx * dx + py[j] * py[i] + 0.01f;
            ax = ax + dx / (d2 * Math.sqrt(d2));
        }
        fx[i] = ax;
        if (ax > 0.0f)
            right = right + (u32)1;
    }
    return right;
}
i32 main(void)
{
    for (u32 i in 0..N)
    {
        px[i] = (float)(i * (u32)37 % (u32)101) * 0.01f;
        py[i] = (float)(i % (u32)13) * 0.1f;
    }
    u32 r = force();
    u32* b = (u32*)&fx[0];
    u32 h = (u32)0;
    for (u32 i in 0..N)
        h = h * (u32)31 + b[i];
    Stdio.printf("%u %u\n", r, h);
    return 0;
}
XC

pass=0; fail=0
note() { echo "note: in force: an outer loop runs as $1 lanes on one thread, each lane its own accumulators in source order (-Wpar-auto)"; }
# check <name> <expected stderr> <xcc arguments...>
check() {
    local name=$1 want=$2
    shift 2
    if ! "$XC" -q -H . "$@" -S -o "$W/out.s" "$W/lanes.xc" > "$W/got" 2>&1; then
        echo "FAIL $name: does not build"; sed 's/^/    /' "$W/got" | head -5
        fail=$((fail + 1)); return
    fi
    printf '%s' "$want" > "$W/want"
    [ -n "$want" ] && echo >> "$W/want"
    if cmp -s "$W/want" "$W/got"; then
        pass=$((pass + 1))
    else
        echo "FAIL $name"; diff "$W/want" "$W/got" | sed 's/^/    /' | head -8
        fail=$((fail + 1))
    fi
}
check arm64        "$(note 4)"  -A arm64 -O2 --par-style=cpu -Wpar-auto
check x86-64       "$(note 4)"  -A x86_64 -msimd=base -O2 --par-style=cpu -Wpar-auto
check avx2         "$(note 8)"  -A x86_64 -msimd=avx2 -O2 --par-style=cpu -Wpar-auto
check avx512       "$(note 16)" -A x86_64 -msimd=avx512 -O2 --par-style=cpu -Wpar-auto
check win64-avx2   "$(note 8)"  -A win64 -msimd=avx2 -O2 --par-style=cpu -Wpar-auto
check O0           ""           -A arm64 -O0 --par-style=cpu -Wpar-auto
check quiet        ""           -A arm64 -O2 --par-style=cpu
# Under auto the loop is a par block: -Wpar-auto says so, and its run's lanes
# are the block's, not reported again.
if "$XC" -q -H . -A arm64 -O2 --par-style=auto -Wpar-auto -S -o "$W/out.s" "$W/lanes.xc" > "$W/got" 2>&1 \
    && grep -q "this loop became a 'par' block" "$W/got" && ! grep -q "note: in" "$W/got"; then
    pass=$((pass + 1))
else
    echo "FAIL auto"; sed 's/^/    /' "$W/got" | head -5; fail=$((fail + 1))
fi

# The lanes give the scalar loop's results.
if "$XC" -q -H . -O0 --par-style=cpu -o "$W/o0" "$W/lanes.xc" && "$XC" -q -H . -O2 --par-style=cpu -o "$W/o2" "$W/lanes.xc" \
    && "$W/o0" > "$W/o0.out" && "$W/o2" > "$W/o2.out" && cmp -s "$W/o0.out" "$W/o2.out"; then
    pass=$((pass + 1))
else
    echo "FAIL run: -O2 differs from -O0"; fail=$((fail + 1))
fi

echo "lanes: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
