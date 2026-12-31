#!/bin/bash
# #2164: wasm32 function locals do not grow with the program. A generated
# program with many classes, global instances and globals, a long straight-line
# function and looped/branched code mixing types must keep every function's
# local count well under the 50,000-local engine limit (main bounded
# independently of the number of globals, and the deferred global initialisers
# in a function of their own), instantiate under node and print the expected
# values. Runs at -O0 and -O2.
# Usage: bash tests/wasm32/locals/run.sh   (from compiler/; XC=... to choose the compiler)
set -e
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
BIN="$ROOT/bin/osx"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
XC="${XC:-$BIN/xcc}"
case "$XC" in /*) ;; *) XC="$PWD/$XC" ;; esac
command -v node > /dev/null || { echo "locals: skipped (no node)"; exit 0; }
command -v python3 > /dev/null || { echo "locals: skipped (no python3)"; exit 0; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

python3 - <<'EOF'
N = 400
K = 300
out = ['#import "Stdio.xc"']
for i in range(N):
    out.append('class C%d : Object { public i32 x; public i32 y; }' % i)
    out.append('C%d* G%d = new C%d();' % (i, i, i))
out.append('''
struct Pair { i32 a; i32 b; }

i32 mix(i32 a, i32 b, i64 c, f64 d)
    {
    i32 t = (i32)(c % (i64)97);
    i32 u = (i32)(d * 2.0 + 0.5);
    i32 v = a + b + t + u;
    if (v > 100)
        v = v - 100;
    else
        v = v + 7;
    return v;
    }

i32 loops(i32 n)
    {
    i32 acc = 0;
    i32 i = 0;
    while (i < n)
        {
        i32 j = 0;
        i32 inner = 0;
        while (j < 8)
            {
            inner = inner + ((i * j) % 13);
            j = j + 1;
            }
        acc = (acc + inner) ^ (i * 7);
        i = i + 1;
        }
    return acc;
    }

i32 straight(void)
    {
    i32 s = 1;
    i64 q = (i64)2;
    f64 f = 0.5;''')
for k in range(K):
    out.append('    i32 a%d = s + %d;' % (k, k))
    out.append('    i32 b%d = a%d %% 17;' % (k, k))
    out.append('    s = s + b%d;' % k)
    out.append('    i64 c%d = q + (i64)%d;' % (k, k))
    out.append('    i64 e%d = c%d & (i64)255;' % (k, k))
    out.append('    q = q + e%d;' % k)
    out.append('    f64 d%d = f + 0.25;' % k)
    out.append('    f = d%d - 0.125;' % k)
out.append('''    return s + (i32)(q & (i64)4095) + (i32)f;
    }

i32 taken(void)
    {
    i32 x = 7;
    i32* p = &x;
    *p = *p + 35;
    Pair pr;
    pr.a = x;
    pr.b = 2;
    i32 r = mix(pr.a, pr.b, (i64)5, 1.5);
    return r;
    }

i32 main(void)
    {
    i32 a = mix(2, 3, (i64)100, 2.0);
    i32 b = loops(20);
    i32 c = straight();
    i32 d = taken();
    i32 e = G0.x + G1.x;
    Object* o = Object.newInstanceOfClass(String.withCString("C7"));
    i32 f = (o != nil) ? 1 : 0;
    Stdio.printf("locals: %d %d %d %d %d %d\\n", a, b, c, d, e, f);
    return 0;
    }
''')
open('prog.xc', 'w').write('\n'.join(out) + '\n')
EOF

python3 - <<'EOF' > expect.txt
s = 1
q = 2
f = 0.5
for k in range(300):
    a = s + k
    b = a % 17
    s = s + b
    c = q + k
    e = c & 255
    q = q + e
    d = f + 0.25
    f = d - 0.125
cval = s + (q & 4095) + int(f)
acc = 0
for i in range(20):
    inner = 0
    for j in range(8):
        inner += (i * j) % 13
    acc = ((acc + inner) ^ (i * 7))
print('locals: %d %d %d %d %d %d' % (19, acc, cval, 59, 0, 1))
EOF
EXPECT="$(cat expect.txt)"

cat > check_wat.py <<'EOF'
import re, sys
txt = open(sys.argv[1]).read()
# Split at the leading two-space "(func " of each function; count the local
# declarations of each.
parts = re.split(r'\n  \(func ', txt)
counts = {}
for p in parts[1:]:
    name = p.split()[0] if p and not p.startswith('(') else '?'
    # name ends at space or '('
    m = re.match(r'(\$[^\s(]+|\([^)]*\))', p)
    if m: name = m.group(1)
    n = len(re.findall(r'\n    \(local \$v', p.split('\n  )', 1)[0]))
    counts[name] = n
main = counts.get('$main', -1)
if main < 0:
    print('no main'); sys.exit(1)
if main > 48:
    print('main has %d locals' % main); sys.exit(1)
gin = {k: v for k, v in counts.items() if k.startswith('$__xtc_ginit_')}
if not gin:
    print('no __xtc_ginit_ function'); sys.exit(1)
if max(gin.values()) > 2000:
    print('ginit has %d locals' % max(gin.values())); sys.exit(1)
mx = max(counts.items(), key=lambda kv: kv[1])
if mx[1] > 2000:
    print('function %s has %d locals' % (mx[0], mx[1])); sys.exit(1)
print('wat ok main=%d ginit=%d max=%d(%s)' % (main, max(gin.values()), mx[1], mx[0]))
EOF

fail=0
for O in 0 2; do
    if "$XC" -A wasm32 -H "$ROOT" -q -O$O -S -o p$O.wat prog.xc > b.log 2>&1 \
       && python3 check_wat.py p$O.wat > w$O.log 2>&1; then
        :
    else
        echo "FAIL locals -O$O: $(cat w$O.log 2>/dev/null || true)"; sed 's/^/  /' b.log | head -10; fail=1
    fi
    if "$XC" -A wasm32 -H "$ROOT" -q -O$O -o p$O prog.xc > b.log 2>&1; then
        out="$(node p$O.js 2>&1)"
        [ "$out" = "$EXPECT" ] && echo "PASS locals -O$O ($(cat w$O.log))" || { echo "FAIL locals -O$O: got '$out' want '$EXPECT'"; fail=1; }
    else
        echo "FAIL locals -O$O: does not build"; sed 's/^/  /' b.log | head -10; fail=1
    fi
done
exit $fail
