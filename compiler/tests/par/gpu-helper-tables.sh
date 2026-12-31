#!/bin/bash
# gpu-helper-tables.sh — a helper function called from a par block that reads
# a read-only global table (#2161): the kernel embeds the table's initial
# values as constant data instead of staying on the CPU. Tables of f32 and
# integer scalars are covered (Metal constant, CUDA global, SPIR-V/WGSL
# workgroup arrays), as are narrow and 64-bit element types. A table of 1 KB
# or more is bound as a read-only global buffer instead. A table the program
# writes must still refuse the helper: the block stays on the CPU and the
# build warns. The native run checks the results and the par report; on
# arm64 macOS the Metal kernel's table declarations are checked in the
# program's image. The x86-64 output's SPIR-V modules are checked with
# spirv-val. On the Windows GPU host the win64 build runs on CUDA and on
# Vulkan; on a host with node and Chrome the wasm32 build runs on WebGPU.
#
#   bash tests/par/gpu-helper-tables.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
SRC=tests/par/gpu-helper-tables/tables.xc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
KERNELS="tfloat tint tu64 tbyte tshort tbig tboth"
WANT_WARN="it calls wlook, which cannot run on the GPU (it uses the global wTbl)"

# check_report LOG LABEL PREFIX: the two results printed, twrite on the CPU,
# and every table kernel on the GPU when the host ran any block on a GPU.
check_report() {
    local log=$1 label=$2
    grep -q 'helper tables bad=0' "$log" \
        || { echo "FAIL gpu-helper-tables: $label: helper tables wrong or missing"; grep -m3 'bad=' "$log"; fail=1; }
    grep -q 'written table bad=0' "$log" \
        || { echo "FAIL gpu-helper-tables: $label: written table wrong or missing"; grep -m3 'bad=' "$log"; fail=1; }
    grep -q 'par: twrite: .* items on the CPU' "$log" \
        || { echo "FAIL gpu-helper-tables: $label: the written table's block did not stay on the CPU"; fail=1; }
    if grep -q 'items on the GPU' "$log"; then
        for k in $KERNELS; do
            grep -q "par: $k: .* items on the GPU" "$log" \
                || { echo "FAIL gpu-helper-tables: $label: $k did not run on the GPU"; fail=1; }
        done
    fi
}

# --- native: results, the warning, the report --------------------------------
"$XC" -q -O2 -H . -o "$W/t" "$SRC" > "$W/b" 2>&1 \
    || { echo "FAIL gpu-helper-tables: does not build"; head -3 "$W/b"; exit 1; }
grep -qF "$WANT_WARN" "$W/b" \
    || { echo "FAIL gpu-helper-tables: no warning that the written table keeps twrite on the CPU"; fail=1; }
XC_PAR=gpu XC_PAR_REPORT=1 "$W/t" > "$W/out" 2>&1; rc=$?
[ $rc = 0 ] || { echo "FAIL gpu-helper-tables: native run exits $rc"; fail=1; }
check_report "$W/out" "native"
grep -q 'items on the GPU' "$W/out" \
    && echo "  ok: native: the table kernels ran on the GPU" \
    || echo "  ok: native: no GPU here; the blocks ran on the CPU"

# --- Metal kernel text (arm64 macOS) -----------------------------------------
if [ "$(uname -s)" = Darwin ] && strings -n 8 "$W/t" > "$W/str" 2>/dev/null; then
    for decl in \
        'constant float tbl_0[8] = {0x1.000000p-1f, -0x1.400000p+0f, 0x1.000000p+1f, 0x1.c00000p+1f, -0x1.000000p-3f, 0x1.300000p+2f, 0x1.000000p+3f, -0x1.080000p+4f};' \
        'constant int tbl_0[8] = {3, -7, 11, 0, 42, -1, 100, 9};' \
        'constant ulong tbl_0[4] = {1311768467463790320ULL, 1ULL, 18446744073709551615ULL, 9223372036854775808ULL};' \
        'constant uchar tbl_0[4] = {250, 1, 128, 7};' \
        'constant short tbl_0[4] = {-300, 7, -1, 32767};'; do
        grep -qxF "$decl" "$W/str" || { echo "FAIL gpu-helper-tables: the Metal kernel lacks: $decl"; fail=1; }
    done
    grep -a -q 'glob=bigTbl:4' "$W/t" \
        || { echo "FAIL gpu-helper-tables: the 1 KB table is not bound as a global buffer"; fail=1; }
    # Only the plain kernel (tboth) embeds the 1 KB table on Metal; the
    # inlined one (tbig) reads it as a buffer.
    n=$(grep -cE '^constant float tbl_[0-9]+\[256\] = \{' "$W/str")
    [ "$n" = 1 ] || { echo "FAIL gpu-helper-tables: $n Metal kernel(s) embed the 1 KB table, want 1 (tboth only)"; fail=1; }
fi

# --- SPIR-V: the x86-64 build's kernels validate ------------------------------
case "$(uname -s)-$(uname -m)" in
    Darwin-*|Linux-x86_64)
        if command -v spirv-val > /dev/null 2>&1; then
            if "$XC" -q -O2 -A x86_64 -H . -o "$W/tx" "$SRC" > "$W/bx" 2>&1; then
                mkdir -p "$W/spv"
                n=$(python3 - "$W/tx" "$W/spv" <<'PY'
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
                [ "${n:-0}" -ge 8 ] || { echo "  FAIL: the x86-64 program carries ${n:-0} SPIR-V kernel(s), want at least 8"; fail=1; }
                grep -a -q 'glob=bigTbl:4' "$W/tx" \
                    || { echo "FAIL gpu-helper-tables: the 1 KB table is not bound as a global buffer"; fail=1; }
                sv=0
                for f in "$W"/spv/*.spv; do
                    [ -f "$f" ] || continue
                    spirv-val "$f" > "$W/v" 2>&1 \
                        || { echo "FAIL gpu-helper-tables: $(basename "$f"): $(head -1 "$W/v")"; fail=1; sv=1; }
                done
                [ $sv = 0 ] && echo "  ok: $n SPIR-V kernel(s) valid"
            else
                echo "FAIL gpu-helper-tables: the x86-64 build fails"; head -3 "$W/bx"; fail=1
            fi
        fi
        ;;
esac

# --- win64: CUDA and Vulkan on the Windows GPU host ---------------------------
WH=${XTC_WIN_GPU_HOST:-$(sed -n 's/^XTC_WIN_GPU_HOST=//p' build.env 2>/dev/null)}
if [ -n "$WH" ] && "$XC" -q -O2 -A win64 -H . -o "$W/tw.exe" "$SRC" > "$W/bw" 2>&1; then
    SSHO="-o BatchMode=yes -o LogLevel=ERROR"
    D="xcc-tables.$$"
    if ssh $SSHO "$WH" "New-Item -ItemType Directory $D | Out-Null" && scp -q $SSHO "$W/tw.exe" "$WH:$D/"; then
        for v in cpu gpu vulkan; do
            case $v in
                cpu) cmd="\$env:XC_PAR='cpu'" ;;
                gpu) cmd="\$env:XC_PAR='gpu'; \$env:XC_PAR_GPU='cuda'" ;;
                vulkan) cmd="\$env:XC_PAR='gpu'; \$env:XC_PAR_GPU='vulkan'" ;;
            esac
            ssh $SSHO "$WH" "cd $D; $cmd; \$env:XC_PAR_REPORT='1'; .\\tw.exe" 2>&1 | tr -d '\r' > "$W/win-$v"
            check_report "$W/win-$v" "win64 ($v)"
            if [ $v != cpu ]; then
                grep -q 'items on the GPU' "$W/win-$v" \
                    || echo "  note: win64 ($v): no block ran on the GPU here"
            fi
        done
        ssh $SSHO "$WH" "Remove-Item -Recurse -Force $D -ErrorAction SilentlyContinue" || true
    fi
fi

# --- wasm32: WebGPU in headless Chrome ----------------------------------------
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
NODE=$(command -v node) || NODE=""
if [ -n "$NODE" ] && [ -x "$CHROME" ]; then
    T=tests/wasm32/threads
    . $T/pages.sh
    mkdir -p "$W/site"
    if "$XC" -q -O2 -A wasm32 -H . -o "$W/site/tables.wasm" "$SRC" > "$W/bg" 2>&1; then
        "$NODE" "$W/site/tables.js" > "$W/expected" 2> "$W/node.err" \
            || { echo "FAIL gpu-helper-tables: wasm32 under node fails"; head -3 "$W/expected"; fail=1; }
        grep -q '^helper tables bad=0$' "$W/expected" && grep -q '^written table bad=0$' "$W/expected" \
            || { echo "FAIL gpu-helper-tables: wasm32 under node gives wrong results"; head -3 "$W/expected"; fail=1; }
        cat > "$W/site/tables.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"><title>tables</title></head><body><pre id="o"></pre>
<script>
const put = (s) => { document.getElementById("o").textContent += s + "\n"; };
globalThis.xccOut = (s) => put("OUT " + s);
globalThis.xccOnExit = (c) => put("EXIT " + c);
console.error = console.warn = console.log = (...a) => put("ERR " + a.map(String).join(" "));
globalThis.xccEnv = { XC_PAR: "gpu", XC_PAR_REPORT: "1" };
</script><script src="tables.js"></script></body></html>
HTML
        page_server 0 0 "$W/site"; PORT=$PAGE_PORT
        page_chrome 0 "$W/profile" --enable-unsafe-webgpu; DP=$PAGE_DPORT
        page_read "http://127.0.0.1:$PORT/tables.html" 300 $DP "$W/chrome"
        page_stop
        grep '^OUT ' "$W/chrome" | sed 's/^OUT //' > "$W/wg.out"
        grep -q '^EXIT 0' "$W/chrome" || { echo "FAIL gpu-helper-tables: WebGPU run did not exit 0"; grep -m3 'ERR\|EXIT' "$W/chrome"; fail=1; }
        cmp -s "$W/wg.out" "$W/expected" \
            || { echo "FAIL gpu-helper-tables: WebGPU output differs from node"; fail=1; }
        if grep -q 'items on the GPU' "$W/chrome"; then
            check_report "$W/chrome" "WebGPU"
            echo "  ok: WebGPU: the table kernels ran on the GPU"
        else
            echo "  note: WebGPU: no adapter ran a block on the GPU"
        fi
    else
        echo "FAIL gpu-helper-tables: wasm32 build fails"; head -3 "$W/bg"; fail=1
    fi
fi

[ $fail = 0 ] && echo "--- gpu-helper-tables: pass ---" || echo "--- gpu-helper-tables: FAIL ---"
exit $fail
