#!/bin/sh
# run_qrdecode.sh -- UXQRDecoder: its checks (codes from UXQRCode as module grids and as pictures turned,
# tilted, noisy, inverted, small; damaged modules corrected; a picture without one), natively and on
# wasm32 (node); then, on macOS, codes from a generator that is not ours, Core Image's, which it must read.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== qrdecode: building =="
"$xcc" -I "$here" "$here/test_qrdecode.xc" -o "$work/t" -q
out=$("$work/t")
printf '%s\n' "$out" | grep -E '^(  ok|  FAIL|PASS|FAIL)'
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== qrdecode: FAIL =="; exit 1; }
if command -v node >/dev/null 2>&1; then
    "$xcc" -A wasm32 -I "$here" "$here/test_qrdecode.xc" -o "$work/tw" -q
    node "$work/tw.js" | grep -q '^PASS' || { echo "== qrdecode: FAIL (wasm32) =="; exit 1; }
    echo "  ok   the same on wasm32"
fi
if [ "$(uname)" = Darwin ]; then
    cc -fobjc-arc "$here/tools/qr/qr_make.m" -framework Foundation -framework CoreImage -framework CoreGraphics -o "$work/qr_make"
    fails=0
    for c in "L 6 0 e3pair:v1:6Q2Z9A7B-KX4M-PL8R-TW3E-YH5N" "Q 5 23 https://example.org/pair?k=Zm9vYmFyYmF6cXV4" \
             "H 8 180 0123456789" "M 4 7 The quick brown fox jumps over the lazy dog, twice: the quick brown fox jumps over the lazy dog."; do
        set -- $c
        lvl=$1 px=$2 deg=$3
        shift 3
        txt="$*"
        "$work/qr_make" "$txt" "$lvl" "$px" "$deg" "$work/p.raw"
        if UX_QR_FILE="$work/p.raw" UX_QR_WANT="$txt" "$work/t" | grep -q '^PASS'; then
            echo "  ok   Core Image's code read ($lvl, $px px, $deg deg): $(printf '%s' "$txt" | cut -c1-30)"
        else
            echo "  FAIL Core Image's code not read ($lvl, $px px, $deg deg)"; fails=$((fails + 1))
        fi
    done
    [ "$fails" -eq 0 ] || { echo "== qrdecode: FAIL =="; exit 1; }
fi
echo "== qrdecode: OK =="
