#!/bin/sh
# run_part_bundle.sh -- the `part-bundle` gate: a kind of part from a signed bundle (UXPartBundle).  The
# dots bundle (test_part_bundle_dots.xc) built with xcc --bundle, loaded by test_part_bundle.xc, used in
# a document; refused when it was built for a newer UXPartPlugin major, and when it provides no
# UXPartPlugin; and two bundles (dots and dotsb) loaded at once and used together.  Natively (macOS or Linux), then win64 under Wine and wasm32 under node (served over
# HTTP, Plugin.loadAsync) where they are.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d)
hp=""
trap '[ -n "$hp" ] && kill $hp 2>/dev/null; [ -n "$KEEP" ] || rm -rf "$work"' EXIT
fail=0
case "$(uname)" in Darwin) ext=dylib ;; *) ext=so ;; esac

# the variants: built against a UXPartPlugin of a newer major; a bundle that is no kind of part
mkdir -p "$work/v2" "$work/src"
sed 's/^protocol UXPartPlugin :version(1\.0)/protocol UXPartPlugin :version(2.0)/' "$here/UXPartPlugin.xc" > "$work/v2/UXPartPlugin.xc"
grep -q ':version(2.0)' "$work/v2/UXPartPlugin.xc" || { echo "== part-bundle: cannot make the 2.0 variant =="; exit 1; }
cp "$here/test_part_bundle_dots.xc" "$work/v2/dots2.xc"
# dotsb: the same kind under another type, green where dots is red
sed -e 's|"application/x-dots"|"application/x-dotsb"|' \
    -e 's|rgba\[i \* (i32)4\] = gBlue\[s\] != (u32)0 ? (u8)0 : (u8)255;|rgba[i * (i32)4] = (u8)0;|' \
    -e 's|rgba\[i \* (i32)4 + (i32)1\] = (u8)0;|rgba[i * (i32)4 + (i32)1] = gBlue[s] != (u32)0 ? (u8)0 : (u8)255;|' \
    "$here/test_part_bundle_dots.xc" > "$work/src/dotsb.xc"
grep -q 'x-dotsb' "$work/src/dotsb.xc" && grep -q 'rgba\[i \* (i32)4\] = (u8)0;' "$work/src/dotsb.xc" || { echo "== part-bundle: cannot make dotsb =="; exit 1; }
cat > "$work/src/other.xc" <<'EOF'
protocol Other :version(1.0)
    {
    static u32 hello(void);
    }
class OtherTool : Object <Other>
    {
    static u32 hello(void) { return (u32)1; }
    }
EOF

check() { # leg, name, wanted text, output
    if printf '%s\n' "$4" | grep -q -- "$3"; then
        echo "$1: ok   $2"
    else
        echo "$1: FAIL $2 (wanted '$3')"; printf '%s\n' "$4" | grep -E 'FAIL|refused' | head -6 | sed 's/^/    /'; fail=1
    fi
}
bundles() { # dir, target args, extension
    d="$1"; shift; e="$1"; shift
    "$xcc" --bundle "$d/dots" --bundle-key "$work/key" --bundle-name dots --publisher Example "$@" -I "$here" \
        -o "$work/dots.$e" "$here/test_part_bundle_dots.xc" > /dev/null
    "$xcc" --bundle "$d/dots2" --bundle-key "$work/key" --bundle-name dots2 "$@" -I "$work/v2" \
        -o "$work/dots2.$e" "$work/v2/dots2.xc" > /dev/null
    "$xcc" --bundle "$d/other" --bundle-key "$work/key" --bundle-name other "$@" \
        -o "$work/other.$e" "$work/src/other.xc" > /dev/null
    "$xcc" --bundle "$d/dotsb" --bundle-key "$work/key" --bundle-name dotsb --publisher Example "$@" -I "$here" \
        -o "$work/dotsb.$e" "$work/src/dotsb.xc" > /dev/null
}

# natively
mkdir -p "$work/native"
bundles "$work/native" "$ext"
"$xcc" -q -I "$here" -o "$work/host" "$here/test_part_bundle.xc"
export XCC_PLUGIN_STORE="$work/store"
check native "loaded and used in a document" "^PASS" "$("$work/host" "$work/native/dots" 2>&1 || true)"
check native "a newer major refused" "refused: the bundle needs UXPartPlugin 2.0, newer than this UXKit's 1.0" "$("$work/host" "$work/native/dots2" refused 2>&1 || true)"
check native "no UXPartPlugin refused" "refused: the bundle provides no UXPartPlugin" "$("$work/host" "$work/native/other" refused 2>&1 || true)"
check native "two bundles together" "^PASS: two part bundles together" "$("$work/host" two "$work/native/dots" "$work/native/dotsb" 2>&1 || true)"

if command -v wine >/dev/null 2>&1; then
    mkdir -p "$work/win"
    bundles "$work/win" dll -A win64
    "$xcc" -q -A win64 -I "$here" -o "$work/win/host.exe" "$here/test_part_bundle.xc"
    # the store by an absolute path: Plugin loads the copy from there with the DLL's own directory searched
    winstore="Z:$(printf '%s' "$work/win/store" | tr / '\\')"
    win() { (cd "$work/win" && XCC_PLUGIN_STORE="$winstore" WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 120 wine host.exe "$@" 2>/dev/null | tr -d '\r') || true; }
    check win64 "loaded and used in a document" "^PASS" "$(win dots)"
    check win64 "a newer major refused" "refused: the bundle needs UXPartPlugin 2.0" "$(win dots2 refused)"
    check win64 "no UXPartPlugin refused" "refused: the bundle provides no UXPartPlugin" "$(win other refused)"
    check win64 "two bundles together" "^PASS: two part bundles together" "$(win two dots dotsb)"
fi

if command -v node >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
    mkdir -p "$work/site"
    bundles "$work/site" wasm -A wasm32
    "$xcc" -q -A wasm32 -I "$here" -o "$work/webhost" "$here/test_part_bundle.xc"
    port=$((8300 + $(od -An -N2 -tu2 /dev/urandom | tr -d ' ') % 600))
    (cd "$work/site" && exec python3 -m http.server $port --bind 127.0.0.1 > "$work/http.log" 2>&1) & hp=$!
    i=0; while [ $i -lt 40 ] && ! curl -s -o /dev/null "http://127.0.0.1:$port/"; do sleep 1; i=$((i + 1)); done
    u="http://127.0.0.1:$port"
    export XCC_PLUGIN_STORE="$work/webstore"
    web() { timeout 60 node "$work/webhost.js" "$@" 2>&1 || true; }
    check wasm32 "loaded and used in a document" "^PASS" "$(web "$u/dots")"
    check wasm32 "a newer major refused" "refused: the bundle needs UXPartPlugin 2.0" "$(web "$u/dots2" refused)"
    check wasm32 "no UXPartPlugin refused" "refused: the bundle provides no UXPartPlugin" "$(web "$u/other" refused)"
    check wasm32 "two bundles together, both loads in flight" "^PASS: two part bundles together" "$(web two "$u/dots" "$u/dotsb")"
fi
[ $fail = 0 ] || { echo "== part-bundle: FAILED =="; exit 1; }
echo "== part-bundle: OK =="
