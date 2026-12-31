#!/bin/bash
# plugin.sh — Plugin.load end to end (bundles-and-plugins.md §4): a signed
# bundle built with xcc --bundle, loaded by a host that provides Fence; the
# plugin calls back through it. Consent, trust on first use, rollback,
# a tampered bundle, a missing protocol, a bundle with no build here.
#     XC=bin/osx/xcc-xc bash tests/bundle/plugin.sh   (the shipped compiler: --bundle is its flag)
cd "$(dirname "$0")/../.."
XC="${XC:-bin/osx/xcc-xc}"
case "$(uname -s)" in
    Darwin) EXT=dylib; OTHER="-A x86_64"; OEXT=so ;;
    *)      EXT=so;    OTHER="";         OEXT="" ;;
esac
L=$(mktemp -d /tmp/plugin.XXXX)
HP=""
trap '[ -n "$HP" ] && { kill $HP; wait $HP; } 2>/dev/null; rm -rf "$L"' EXIT
rc=0
check() { # name, expected text, command...
    local n="$1" want="$2"; shift 2
    "$@" > "$L/out" 2>&1
    if grep -q -- "$want" "$L/out"; then
        echo "PASS plugin $n"
    else
        echo "FAIL plugin $n (wanted '$want')"; sed 's/^/    /' "$L/out" | head -6; rc=1
    fi
}
export XCC_PLUGIN_STORE="$L/store"
"$XC" --bundle "$L/spice" --bundle-key "$L/key" --bundle-version 1.1 --publisher Example \
    -o "$L/spice.$EXT" tests/bundle/spice.xc > /dev/null || { echo "FAIL plugin build"; exit 1; }
"$XC" -q -H . -o "$L/host" tests/bundle/plughost.xc || { echo "FAIL plugin host build"; exit 1; }

check "no consent callback"   "refused: spice is not trusted yet" "$L/host" "$L/spice" none
check "consent refused"       "refused: spice was not trusted"   "$L/host" "$L/spice" no
check "consent given"         "run -> 17"                        "$L/host" "$L/spice" yes
# The origin record (plugin-abi.md §7) sits beside the store copy: a path load
# records local <path>.
orig_spice=$(ls "$XCC_PLUGIN_STORE"/*-spice-1.1.origin 2>/dev/null | head -1)
if [ -n "$orig_spice" ] && grep -q "^local $L/spice$" "$orig_spice"; then
    echo "PASS plugin a path load records a local origin"
else
    echo "FAIL plugin a path load records a local origin ($orig_spice: $(cat "$orig_spice" 2>/dev/null))"; rc=1
fi
check "unprovided protocol"   "does not provide: none"           "$L/host" "$L/spice" yes
check "callback into the host" "host emit spice 5"               "$L/host" "$L/spice" yes
check "trusted after"         "run -> 17"                        "$L/host" "$L/spice" none

# An older version, same key: refused (rollback).
"$XC" --bundle "$L/old" --bundle-key "$L/key" --bundle-name spice --bundle-version 1.0 \
    -o "$L/old.$EXT" tests/bundle/spice.xc > /dev/null
check "rollback refused"      "older than 1.1"                   "$L/host" "$L/old" none

# The same name from another key is a different plugin: asked again.
"$XC" --bundle "$L/other" --bundle-key "$L/key2" --bundle-name spice --bundle-version 9.0 \
    -o "$L/other.$EXT" tests/bundle/spice.xc > /dev/null
check "another key is asked"  "refused: spice is not trusted yet" "$L/host" "$L/other" none

# Tampered after signing.
cp -R "$L/spice" "$L/bad"; printf x >> "$L/bad/Exec/"*/spice.$EXT
check "tampered refused"      "refused: .*changed"               "$L/host" "$L/bad" yes

# A bundle with no build for this platform.
if [ -n "$OEXT" ]; then
    "$XC" --bundle "$L/away" --bundle-key "$L/key" --bundle-name spice --bundle-version 1.2 $OTHER \
        -o "$L/away.$OEXT" tests/bundle/spice.xc > /dev/null
    check "no build here"     "has no build for"                 "$L/host" "$L/away" yes
fi

# A host that does not provide Fence.
sed 's/^    Plugin.provide(.*$//' tests/bundle/plughost.xc > "$L/bare.xc"
"$XC" -q -H . -o "$L/bare" "$L/bare.xc"
check "missing protocol"      "this program does not provide"   "$L/bare" "$L/spice" yes

# loadAsync and p.table(proto) natively: the host calls a protocol the
# plugin provides (tests/bundle/web/, the same sources as on the web).
"$XC" --bundle "$L/sw" --bundle-key "$L/key" --bundle-name sw -o "$L/sw.$EXT" tests/bundle/web/spiceweb.xc > /dev/null
"$XC" -q -H . -o "$L/webhost" tests/bundle/web/webhost.xc
check "loadAsync + table"     "sum -> 10, first byte now 99"     "$L/webhost" "$L/sw" yes
check "provided version"      "provides Spice 1.0, Nonesuch nil" "$L/webhost" "$L/sw" yes
check "loadAsync with a block" "done: the load it started"       "$L/webhost" "$L/sw" yes
check "a protocol handle"     "handle run -> 17, same handle again: yes" "$L/webhost" "$L/sw" yes

# The manifest claims a protocol the code does not have, signed by the
# publisher's own key: refused from the code's export table, before loading.
"$XC" -q -H . -o "$L/bundletool" tests/bundle/bundletool.xc
"$XC" --bundle "$L/ghost" --bundle-key "$L/key" --bundle-name ghost -o "$L/ghost.$EXT" tests/bundle/spice.xc > /dev/null
sed -i.bak 's/"provides": {}/"provides": {"Ghost": "1.0"}/' "$L/ghost/bundle.json"; rm -f "$L/ghost/bundle.json.bak"
"$L/bundletool" sign "$L/ghost" "$L/key" > /dev/null
check "export table checked"  "says it provides Ghost, but its code has no _XtP_Ghost\$table" "$L/host" "$L/ghost" yes

# A hash-pinned link names the manifest's exact bytes: no prompt; another
# hash is refused.
"$XC" --bundle "$L/pinned" --bundle-key "$L/key" --bundle-name pinned -o "$L/pinned.$EXT" tests/bundle/spice.xc > /dev/null
H=$( (command -v sha256sum > /dev/null && sha256sum || shasum -a 256) < "$L/pinned/bundle.json" | cut -c1-64)
check "pinned link, no prompt" "run -> 17"                      "$L/host" "$L/pinned@sha256:$H" none
check "pinned link, wrong"    "not the bundle the link names"   "$L/host" "$L/pinned@sha256:$(echo $H | tr 0-9a-f 1-9a-f0)" none

# A curated program (--trust key.pub) loads only its publishers' plugins.
"$XC" -q -H . --trust "$L/key.pub" -o "$L/curated" tests/bundle/plughost.xc
check "curated, trusted"      "run -> 17"                       "$L/curated" "$L/spice" yes
check "curated, other key"    "a publisher this program was not built to trust" "$L/curated" "$L/other" yes

# Key rotation: key A hands "rot" over to key B; B's build loads with no
# prompt, A is retired, a forged hand-over is refused, as is a rollback.
rb() { "$XC" --bundle "$L/$1" --bundle-name rot -o "$L/$1.$EXT" tests/bundle/spice.xc "${@:2}" > /dev/null; }
rb rotA --bundle-key "$L/keyA" --bundle-version 1.0
check "rotation: first"       "run -> 17"                       "$L/host" "$L/rotA" yes
rb rotB --bundle-key "$L/keyB" --bundle-version 1.1 --rotate-from "$L/keyA"
check "rotation: handed over" "run -> 17"                       "$L/host" "$L/rotB" none
rb rotA2 --bundle-key "$L/keyA" --bundle-version 1.2
check "rotation: old retired" "refused: rot is not trusted yet" "$L/host" "$L/rotA2" none
rb rotC --bundle-key "$L/keyB" --bundle-version 1.3 --rotate-from "$L/keyA"
sed -i.bak -e 's/"rotation": "f/"rotation": "0/; t' -e 's/"rotation": "./"rotation": "f/' "$L/rotC/bundle.json"
cmp -s "$L/rotC/bundle.json" "$L/rotC/bundle.json.bak" && echo "FAIL plugin rotation: the forgery changed nothing"; rm -f "$L/rotC/bundle.json.bak"
"$L/bundletool" sign "$L/rotC" "$L/keyB" > /dev/null
check "rotation: forged"      "the key rotation does not verify" "$L/host" "$L/rotC" none
rb rotD --bundle-key "$L/keyD" --bundle-version 1.0 --rotate-from "$L/keyB"
check "rotation: no rollback" "older than 1.1"                  "$L/host" "$L/rotD" none

# A plugin that needs a library the system does not provide: refused unless
# it ships in the bundle (--bundle-lib), and then loaded from the copy.
mkdir -p "$L/deplib"
ROOT=$(pwd); XCA="$(cd "$(dirname "$XC")" && pwd)/$(basename "$XC")"
(cd "$L/deplib" && "$XCA" --emit-lib -H "$ROOT" -q -o libSpicelib.$EXT "$ROOT/tests/bundle/Spicelib.xc")
check "undeclared dependency" "which is not a system library"   "$XC" --bundle "$L/dep" --bundle-key "$L/key" -L "$L/deplib" -o "$L/dep.$EXT" tests/bundle/spicedep.xc
"$XC" --bundle "$L/dep" --bundle-key "$L/key" -L "$L/deplib" --bundle-lib "$L/deplib/libSpicelib.$EXT" \
    -o "$L/dep.$EXT" tests/bundle/spicedep.xc > /dev/null
check "a shipped dependency"  "run -> 34"                       "$L/host" "$L/dep" yes

# URL bundles (§2b): fetched into the private store, checked file by file,
# the domain asked about the key when it is the host, offline from the copy.
mkdir -p "$L/site/.well-known"
"$XC" --bundle "$L/site/net" --bundle-key "$L/key" --bundle-name net --publisher-domain 127.0.0.1 \
    -o "$L/net.$EXT" tests/bundle/spice.xc > /dev/null
"$XC" --bundle "$L/site/gone" --bundle-key "$L/key3" --bundle-name gone --publisher-domain 127.0.0.1 \
    -o "$L/gone.$EXT" tests/bundle/spice.xc > /dev/null
cp -R "$L/site/net" "$L/site/badnet"; printf x >> "$L/site/badnet/Exec/"*/net.$EXT
kid() { python3 -c "import hashlib,sys; print(hashlib.sha256(bytes.fromhex(open(sys.argv[1]).read().strip())).hexdigest())" "$1.pub"; }
printf '{"keys": ["%s"], "revoked": ["%s"]}\n' "$(kid "$L/key")" "$(kid "$L/key3")" > "$L/site/.well-known/xc-bundle-keys"
PORT=$((8300 + RANDOM % 600))
(cd "$L/site" && exec python3 -m http.server $PORT --bind 127.0.0.1 > "$L/http.log" 2>&1) & HP=$!
for i in $(seq 1 40); do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && break; perl -e 'select(undef,undef,undef,0.25)'; done
U="http://127.0.0.1:$PORT"
check "url: domain vouches"   "asked about net from '' (domain '127.0.0.1')" "$L/host" "$U/net" yes
# §6: a shared-state plugin cannot run out of process, so it is refused from
# the network at load, after the copy is stored and its origin recorded.
check "url: shared-state refused" "loaded from the network, and a shared-state plugin can only run in process" "$L/host" "$U/net" yes
orig_net=$(ls "$XCC_PLUGIN_STORE"/*-net-1.0.origin 2>/dev/null | head -1)
if [ -n "$orig_net" ] && grep -q "^network $U/net$" "$orig_net"; then
    echo "PASS plugin a URL load records a network origin"
else
    echo "FAIL plugin a URL load records a network origin ($orig_net: $(cat "$orig_net" 2>/dev/null))"; rc=1
fi
check "url: tampered"         "has changed since it was signed" "$L/host" "$U/badnet" yes
check "url: not there"        "bundle.json: HTTP 404"           "$L/host" "$U/nothing" yes
check "url: revoked key"      "has revoked the key"             "$L/host" "$U/gone" yes
kill $HP; wait $HP 2>/dev/null; HP=""
check "url: offline copy"     "loaded from the network, and a shared-state plugin can only run in process" "$L/host" "$U/net" yes
check "url: path load keeps network origin" "loaded from the network, and a shared-state plugin can only run in process" "$L/host" "$L/site/net" yes
if [ -n "$orig_net" ] && grep -q "^network " "$orig_net"; then
    echo "PASS plugin a network origin is not downgraded by a path load"
else
    echo "FAIL plugin a network origin is not downgraded by a path load ($(cat "$orig_net" 2>/dev/null))"; rc=1
fi
printf x >> "$XCC_PLUGIN_STORE/"*-net-1.0/Exec/*/net.$EXT
check "url: changed copy"     "has changed since it was signed" "$L/host" "$U/net" none
# Removing the store entry and its origin record is what clears the record:
# the same bundle by path is local again.
rm -rf "$XCC_PLUGIN_STORE/"*-net-1.0 "$XCC_PLUGIN_STORE/"*-net-1.0.origin
check "url: removed entry is local by path" "run -> 17" "$L/host" "$L/site/net" yes

# D2: a bundle given by path that the OS still marks as downloaded is
# network, and clearing the mark does not undo a network record.
if [ "$(uname -s)" = Darwin ] && command -v xattr > /dev/null 2>&1; then
    "$XC" --bundle "$L/q1" --bundle-key "$L/key" --bundle-name q1 --bundle-version 1.0 \
        -o "$L/q1.$EXT" tests/bundle/spice.xc > /dev/null
    cp -R "$L/q1" "$L/q1dl"
    xattr -w com.apple.quarantine "0081;00000000;Safari;" "$L/q1dl"
    check "d2: a quarantined path bundle is network" "loaded from the network, and a shared-state plugin can only run in process" "$L/host" "$L/q1dl" yes
    xattr -d com.apple.quarantine "$L/q1dl" 2>/dev/null
    check "d2: clearing the mark does not undo a network record" "loaded from the network, and a shared-state plugin can only run in process" "$L/host" "$L/q1dl" yes
    "$XC" --bundle "$L/q2" --bundle-key "$L/key" --bundle-name q2 --bundle-version 1.0 \
        -o "$L/q2.$EXT" tests/bundle/spice.xc > /dev/null
    check "d2: an unmarked path bundle is local" "run -> 17" "$L/host" "$L/q2" yes
fi

# Built in one place, signed in another: --no-sign lays a bundle out (for
# two platforms here) with no signature, nothing loads it, --sign-bundle
# refuses one changed on the way and signs one that was not.
"$XC" --bundle "$L/split" --no-sign --bundle-name split -o "$L/split.$EXT" tests/bundle/spice.xc > /dev/null
[ -n "$OTHER" ] && "$XC" --bundle "$L/split" --no-sign --bundle-name split $OTHER -o "$L/split.$OEXT" tests/bundle/spice.xc > /dev/null
check "unsigned not loaded"   "the bundle is not signed"        "$L/host" "$L/split" yes
cp -R "$L/split" "$L/splitbad"; printf x >> "$L/splitbad/Exec/"*/split.$EXT
check "changed: not signed"   "has changed since the manifest was written" "$XC" --sign-bundle "$L/splitbad" --bundle-key "$L/key"
check "signed elsewhere"      "signed by key"                   "$XC" --sign-bundle "$L/split" --bundle-key "$L/key"
check "then loaded"           "run -> 17"                       "$L/host" "$L/split" yes
check "default key is 0600"   "^-rw-------"                     ls -l "$L/key"

# Developer properties: readonly and writeable values in the signed manifest,
# a user's overrides in the app's Settings, across updates of the bundle.
P="$L/props"; ST="$L/props.settings"
pb() { "$XC" --bundle "$P" --bundle-key "$L/key" --bundle-name props -o "$L/props.$EXT" tests/bundle/spice.xc "$@" > /dev/null; }
"$XC" -q -H . -o "$L/propshost" tests/bundle/propshost.xc
pb --bundle-version 1.0 --property endpoint=https://example.org --setting theme=dark
check "properties read"       "theme: info=dark value=dark writeable=yes overridden=no" "$L/propshost" "$P" "$ST" show theme
check "readonly refused"      "set endpoint -> no, notified 0"  "$L/propshost" "$P" "$ST" set endpoint x
check "a user's value"        "set theme -> yes, notified 1"    "$L/propshost" "$P" "$ST" set theme light
check "kept across runs"      "value=light writeable=yes overridden=yes defaultChanged=no" "$L/propshost" "$P" "$ST" show theme
pb --bundle-version 1.1 --property endpoint=https://example.org --setting theme=blue
check "user wins an update"   "info=blue value=light writeable=yes overridden=yes defaultChanged=yes" "$L/propshost" "$P" "$ST" show theme
pb --bundle-version 1.2 --property endpoint=https://example.org --property theme=red
check "moved to readonly"     "info=red value=red writeable=no overridden=no" "$L/propshost" "$P" "$ST" show theme
pb --bundle-version 1.3 --property endpoint=https://example.org --setting theme=blue
check "writeable again"       "info=blue value=light writeable=yes overridden=yes" "$L/propshost" "$P" "$ST" show theme
check "reset"                 "reset theme, notified 1"         "$L/propshost" "$P" "$ST" reset theme
check "manifest again"        "info=blue value=blue writeable=yes overridden=no" "$L/propshost" "$P" "$ST" show theme
check "user state"            "set note -> yes"                 "$L/propshost" "$P" "$ST" set note hello
check "kept per publisher"    "bundle\.[0-9a-f]\{64\}\.props\.note = hello" cat "$ST"
check "a bad key refused"     "is not a property name"          "$XC" --bundle "$L/pbad" --bundle-key "$L/key" -o "$L/pbad.$EXT" tests/bundle/spice.xc --property a.b=x
check "a key in both refused" "both readonly and writeable"     "$XC" --bundle "$L/pbad" --bundle-key "$L/key" -o "$L/pbad.$EXT" tests/bundle/spice.xc --property k=1 --setting k=2

# The object ABI (#39): the manifest records it per platform with the xcc
# that built the code, and code built for another ABI, or by an xcc that did
# not record it, is refused before it is loaded. Each copy is re-signed with
# the same key after the edit, so only the ABI check can refuse it.
check "manifest records the ABI" '"abi": {"' cat "$L/spice/bundle.json"
check "manifest records the xcc" '"xcc": {"' cat "$L/spice/bundle.json"
cp -R "$L/spice" "$L/abi1"
sed -E 's/("abi": \{[^}]*": ")[0-9]+(\+rt)?"/\19"/' "$L/spice/bundle.json" > "$L/abi1/bundle.json"
"$XC" --sign-bundle "$L/abi1" --bundle-key "$L/key" > /dev/null
check "another ABI refused"   "(ABI 9); this program needs ABI"  "$L/host" "$L/abi1" yes
cp -R "$L/spice" "$L/abi0"
grep -v '^  "abi": ' "$L/spice/bundle.json" > "$L/abi0/bundle.json"
"$XC" --sign-bundle "$L/abi0" --bundle-key "$L/key" > /dev/null
check "no ABI refused"        "does not say which object ABI"    "$L/host" "$L/abi0" yes

# libRuntime (2026-11-03): a plugin that shares the program's libRuntime says
# so in its ABI ("+rt"), and a program that does not link libRuntime refuses
# it before it is loaded (its need would otherwise be searched for on disk).
if grep -qE '"abi": \{[^}]*\+rt"' "$L/spice/bundle.json"; then
    "$XC" -q -H . --no-runtime-lib -o "$L/hoststatic" tests/bundle/plughost.xc \
        || { echo "FAIL plugin --no-runtime-lib host build"; rc=1; }
    check "a host without libRuntime refuses it" "which this program does not link" "$L/hoststatic" "$L/spice" yes
fi


# By-protocol plugin images (#1860, plugin-abi.md §4, §5): a unit with :ipc
# protocols gets the boundary entry points (xcplugin1_open/call/close/free)
# and its manifest records them -- each protocol it provides, and each host
# protocol it declares :requires, with its version, methods and hashes --
# and its abi is protocol/1.
"$XC" --bundle "$L/proto" --bundle-key "$L/key" --bundle-name proto -o "$L/proto.$EXT" tests/bundle/proto.xc > /dev/null \
    || { echo "FAIL plugin build (protocol records)"; rc=1; }
check "protocol abi recorded"  ': "protocol/1"}'  cat "$L/proto/bundle.json"
check "protocol abi key"       '"abi": {'            cat "$L/proto/bundle.json"
check "it provides Spice"      '"Spice": {"hashes": \["4def35861ba46f5c", "5a8f6e2d8fc2c206"\], "methods": \["render", "name"\], "version": "1.2"}' cat "$L/proto/bundle.json"
check "it requires Fence"      '"Fence": {"hashes": \["0cd72ca4c5b3ed6d"\], "methods": \["emit"\], "version": "2.1"}' cat "$L/proto/bundle.json"
plib=$(ls "$L"/proto/Exec/*/proto."$EXT" | head -1)
syms=$(nm -g "$plib" 2>/dev/null | grep -cE ' T _?xcplugin1_(open|call|close|free)$')
check "the boundary entry points are exported" "^4$" echo "$syms"
# A by-protocol image is a plain build (plugin-abi.md §2, §3): own runtime
# and standard library, Exec only, no libRuntime, and only those four
# symbols exported.
[ -d "$L/proto/Shared" ] && { echo "FAIL plugin a by-protocol bundle has a Shared build"; rc=1; }
if [ "$(uname -s)" = Darwin ]; then
    otool -L "$plib" 2>/dev/null | grep -q libRuntime && { echo "FAIL plugin a by-protocol image needs libRuntime"; rc=1; }
    nex=$(nm -gU "$plib" 2>/dev/null | grep -c ' _')
else
    readelf -d "$plib" 2>/dev/null | grep -q libRuntime && { echo "FAIL plugin a by-protocol image needs libRuntime"; rc=1; }
    nex=$(nm -D --defined-only "$plib" 2>/dev/null | grep -cE ' [TDBR] ')
fi
check "a by-protocol image exports only the boundary" "^4$" echo "$nex"
check "a by-protocol plugin linking an xc library is refused" "cannot ship or link an xc library" \
    "$XC" --bundle "$L/badlibproto" --bundle-key "$L/key" --bundle-name badlibproto \
    --bundle-lib "$L/deplib/libSpicelib.$EXT" -o "$L/badlibproto.$EXT" tests/bundle/proto.xc
# ...and one that imports an xc library without --bundle-lib is refused too.
awk '{ print } /#import "Plugin.xc"/{ print "#import <Spicelib>" }' tests/bundle/proto.xc | \
    sed 's|reply(String.withCString("spice"), nil);|i32 t = Helper.twice((i32)3); reply(t == (i32)6 ? String.withCString("spice") : String.withCString("bad"), nil);|' \
    > "$L/importlib.xc"
check "a by-protocol plugin importing an xc library is refused" "cannot link an xc library" \
    "$XC" --bundle "$L/badimp" --bundle-key "$L/key" --bundle-name badimp \
    -L "$L/deplib" -o "$L/badimp.$EXT" "$L/importlib.xc"

# A by-protocol image may not drift from its declaration: Plugin.host(P)
# for a protocol no `bundle requires P;` names is refused, and so is a class
# conforming to a required protocol, a requires naming no :ipc protocol of
# the unit, or two classes providing one protocol.
sed '/^bundle requires Fence;$/d' tests/bundle/proto.xc > "$L/undeclared.xc"
printf '\ni32 use(void) { Plugin.host(Fence.ipc()); return 0; }\n' >> "$L/undeclared.xc"
check "host(undeclared) refused" "the bundle must declare the host protocol it requires" \
    "$XC" --bundle "$L/badhost" --bundle-key "$L/key" --bundle-name badhost -o "$L/badhost.$EXT" "$L/undeclared.xc"
cp tests/bundle/proto.xc "$L/reqconf.xc"
printf '\nclass FenceImpl <Fence>\n    {\n    void emit(Data* bytes, block reply void(i32 used, Error* e)) { reply((i32)0, nil); }\n    }\n' >> "$L/reqconf.xc"
check "conforming to a required protocol refused" "which this bundle requires" \
    "$XC" --bundle "$L/badreq" --bundle-key "$L/key" --bundle-name badreq -o "$L/badreq.$EXT" "$L/reqconf.xc"
sed 's/^bundle requires Fence;$/bundle requires Nonesuch;/' tests/bundle/proto.xc > "$L/nosuch.xc"
check "requires an unknown protocol refused" "this unit declares no :ipc protocol Nonesuch" \
    "$XC" --bundle "$L/badreq2" --bundle-key "$L/key" --bundle-name badreq2 -o "$L/badreq2.$EXT" "$L/nosuch.xc"
{ cat tests/bundle/proto.xc; sed -n '/^class SpiceImpl/,$p' tests/bundle/proto.xc | sed 's/SpiceImpl/SpiceToo/'; } > "$L/twice.xc"
check "two classes for one protocol refused" "both conform to Spice" \
    "$XC" --bundle "$L/badtwo" --bundle-key "$L/key" --bundle-name badtwo -o "$L/badtwo.$EXT" "$L/twice.xc"

# By-protocol plugin end to end (#1860, plugin-abi.md §4-§6): a host loads
# the image and opens Spice through Plugin.open(iface); render works on a
# SharedBuffer (the regions move read-only across the boundary) and calls
# back into the host through Fence (Plugin.host on the plugin's side,
# Plugin.provide(iface, impl) on the host's). Version checks at load
# (requires: same major, host minor >= plugin's) and at open (provides:
# same major) refuse before a method runs. Out of process (§9): the plugin
# runner is built from its shipped source and handed to the host through
# XCC_PLUGIN_RUNNER (or found beside the host as <host>-plugin-runner).
"$XC" -q -H . -o "$L/protohost" tests/bundle/protohost.xc > /dev/null \
    || { echo "FAIL plugin build (protocol host)"; rc=1; }
"$XC" -q -H . -o "$L/protorun" tests/bundle/protorun.xc > /dev/null \
    || { echo "FAIL plugin build (protocol runner host)"; rc=1; }
"$XC" -q -H . -o "$L/runner" support/generic/plugin-runner/PluginRunner.xc > /dev/null \
    || { echo "FAIL plugin build (runner)"; rc=1; }
export XCC_PLUGIN_RUNNER="$L/runner"
export XCC_PLUGIN_STORE="$L/pstore"
check "a by-protocol plugin opens and calls" "name spice (none)" "$L/protohost" "$L/proto" yes
check "render replies a SharedBuffer" "render 6 bytes, read-only yes: 13 23 33 43 13 23 (none)" "$L/protohost" "$L/proto" yes
check "the plugin calls the host protocol" "host emit 6 bytes: 13 23 33 43 13 23" "$L/protohost" "$L/proto" yes
check "an implementation error reaches the host" "render without a source: no source" "$L/protohost" "$L/proto" yes
sed '/Plugin.provide(Fence.ipc()/d' tests/bundle/protohost.xc > "$L/nofence.xc"
"$XC" -q -H . -o "$L/nofence" "$L/nofence.xc" > /dev/null
check "a required host protocol missing" "needs Fence 2.1, which this program does not provide" "$L/nofence" "$L/proto" yes
sed 's/protocol Fence :version(2.1) :ipc/protocol Fence :version(3.1) :ipc/' tests/bundle/protohost.xc > "$L/fence31.xc"
"$XC" -q -H . -o "$L/fence31" "$L/fence31.xc" > /dev/null
check "a required protocol's major mismatch" "needs Fence 2.1; this program provides 3.1" "$L/fence31" "$L/proto" yes
sed 's/protocol Fence :version(2.1) :ipc/protocol Fence :version(2.2) :ipc/' tests/bundle/protohost.xc > "$L/fence22.xc"
"$XC" -q -H . -o "$L/fence22" "$L/fence22.xc" > /dev/null
check "a newer host minor is accepted" "render 6 bytes, read-only yes: 13 23 33 43 13 23 (none)" "$L/fence22" "$L/proto" yes
sed 's/protocol Spice :version(1.2) :ipc/protocol Spice :version(2.0) :ipc/' tests/bundle/protohost.xc > "$L/spice20.xc"
"$XC" -q -H . -o "$L/spice20" "$L/spice20.xc" > /dev/null
check "a provided protocol's major mismatch" "the plugin has Spice 1.2; this program uses Spice 2.x" "$L/spice20" "$L/proto" yes
sed 's/Spice\* s = (Spice\* ?)p.open(Spice.ipc());/Spice* s = (Spice* ?)p.openIsolated(Spice.ipc());/' tests/bundle/protohost.xc > "$L/iso.xc"
"$XC" -q -H . -o "$L/iso" "$L/iso.xc" > /dev/null
check "openIsolated runs the plugin out of process" "render 6 bytes, read-only yes: 13 23 33 43 13 23 (none)" "$L/iso" "$L/proto" yes
check "the plugin calls the host out of process" "host emit 6 bytes: 13 23 33 43 13 23" "$L/iso" "$L/proto" yes
check "an error crosses the runner" "render without a source: no source" "$L/iso" "$L/proto" yes
cp "$L/runner" "$L/protohost-plugin-runner"
check "the runner is found beside the host" "name spice (none)" env -u XCC_PLUGIN_RUNNER "$L/protohost" "$L/proto" yes
rm -f "$L/protohost-plugin-runner"
check "a crashed runner fails the call interrupted" "crash 0: IPC: the plugin runner exited or crashed during the call" "$L/protorun" "$L/proto" crash
check "the next call starts a new runner" "round 0: spice (none)" "$L/protorun" "$L/proto" crash
check "a restart cap invalidates the connection" "round 4: nil (IPC: the plugin runner stopped too many times in a minute)" "$L/protorun" "$L/proto" crash
check "a copy tampered after load is refused by the runner" "the plugin copy failed verification" "$L/protorun" "$L/proto" tamper
"$L/protorun" "$L/proto" close > "$L/out" 2>&1
if grep -q "name spice" "$L/out" && grep -q "closed" "$L/out" && ! pgrep -f "$L/runner --fd" > /dev/null; then
    echo "PASS plugin closing the connection ends the runner"
else
    echo "FAIL plugin closing the connection ends the runner"; sed 's/^/    /' "$L/out" | head -6; rc=1
fi
sed 's/Spice\* s = (Spice\* ?)p.open(Spice.ipc());/Spice* s = (Spice* ?)p.openInProcess(Spice.ipc());/' tests/bundle/protohost.xc > "$L/nopin.xc"
"$XC" -q -H . -o "$L/nopin" "$L/nopin.xc" > /dev/null
if command -v python3 > /dev/null 2>&1; then
    PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')
    (cd "$L/proto" && exec python3 -m http.server "$PORT" --bind 127.0.0.1) > /dev/null 2>&1 &
    HP=$!
    sleep 1
    export XCC_PLUGIN_STORE="$L/nstore"
    check "a network protocol/1 plugin opens out of process" "name spice (none)" \
        "$L/protohost" "http://127.0.0.1:$PORT" yes
    check "its calls cross the runner" "render 6 bytes, read-only yes: 13 23 33 43 13 23 (none)" \
        "$L/protohost" "http://127.0.0.1:$PORT" yes
    check "its host calls cross the runner" "host emit 6 bytes: 13 23 33 43 13 23" \
        "$L/protohost" "http://127.0.0.1:$PORT" yes
    check "openInProcess refuses a network plugin" "was loaded from the network: it runs out of process only" \
        "$L/nopin" "http://127.0.0.1:$PORT" yes
    kill $HP 2>/dev/null; wait $HP 2>/dev/null; HP=""
    check "a cached network plugin still opens out of process" "name spice (none)" \
        "$L/protohost" "http://127.0.0.1:$PORT" yes
    export XCC_PLUGIN_STORE="$L/pstore"
fi
if [ "$(uname -s)" = Darwin ] && command -v xattr > /dev/null 2>&1; then
    export XCC_PLUGIN_STORE="$L/qstore"
    cp -R "$L/proto" "$L/protq"
    rm -f "$L/protq/bundle.json.origin" 2>/dev/null
    xattr -w com.apple.quarantine "0081;00000000;Safari;" "$L/protq"
    check "d2: a quarantined protocol/1 path bundle runs out of process" "name spice (none)" \
        "$L/protohost" "$L/protq" yes
    check "d2: openInProcess refuses a quarantined protocol/1 bundle" "was loaded from the network: it runs out of process only" \
        "$L/nopin" "$L/protq" yes
    export XCC_PLUGIN_STORE="$L/pstore"
fi

# Windows, out of process under Wine when it is installed: the runner sits
# beside the host as <host>-plugin-runner.exe, the channel is a message-mode
# named pipe, and SharedBuffer regions travel as section handles. Builds the
# win64 row where the tree holds only the host's.
if command -v wine > /dev/null 2>&1; then
    ROOT=$PWD; BIN=$(cd "$(dirname "$XC")" && pwd); TMP=$L
    . tests/crossmod/row-home.sh
    ROW=x86_64-windows
    if rowok win64 > /dev/null 2>&1; then
        export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-gates}" WINEDLLOVERRIDES="winedbg.exe=d"
        W="$L/win"; mkdir -p "$W"
        WH=$(homefor win64)
        "$XC" -H "$WH" -A win64 --bundle "$W/proto" --bundle-key "$L/key" --bundle-name proto \
            -o "$W/proto.dll" tests/bundle/proto.xc > /dev/null 2>&1 \
            || { echo "FAIL plugin build (win64 protocol bundle)"; rc=1; }
        "$XC" -q -H "$WH" -A win64 -o "$W/protohost.exe" tests/bundle/protohost.xc > /dev/null 2>&1 \
            || { echo "FAIL plugin build (win64 protocol host)"; rc=1; }
        "$XC" -q -H "$WH" -A win64 -o "$W/protorun.exe" tests/bundle/protorun.xc > /dev/null 2>&1 \
            || { echo "FAIL plugin build (win64 runner host)"; rc=1; }
        "$XC" -q -H "$WH" -A win64 -o "$W/runner.exe" support/generic/plugin-runner/PluginRunner.xc > /dev/null 2>&1 \
            || { echo "FAIL plugin build (win64 runner)"; rc=1; }
        sed 's/Spice\* s = (Spice\* ?)p.open(Spice.ipc());/Spice* s = (Spice* ?)p.openIsolated(Spice.ipc());/' \
            tests/bundle/protohost.xc > "$W/iso.xc"
        "$XC" -q -H "$WH" -A win64 -o "$W/iso.exe" "$W/iso.xc" > /dev/null 2>&1 \
            || { echo "FAIL plugin build (win64 isolated host)"; rc=1; }
        cp "$(dirname "$(rowlib win64)")"/libRuntime*.dll "$W/" 2> /dev/null
        cp "$W/runner.exe" "$W/protohost-plugin-runner.exe"
        cp "$W/runner.exe" "$W/protorun-plugin-runner.exe"
        cp "$W/runner.exe" "$W/iso-plugin-runner.exe"
        wcheck() { # name, wanted text, program and arguments
            local n="$1" want="$2"; shift 2
            ( cd "$W" && env -u XCC_PLUGIN_RUNNER XCC_PLUGIN_STORE="Z:$W/store" \
                perl -e 'alarm 120; exec @ARGV' wine "$@" ) 2> /dev/null | tr -d '\r' > "$W/out"
            if grep -q -- "$want" "$W/out"; then
                echo "PASS plugin win64 runner $n"
            else
                echo "FAIL plugin win64 runner $n (wanted '$want')"; sed 's/^/    /' "$W/out" | head -6; rc=1
            fi
        }
        wcheck "opens in process and calls" "name spice (none)" ./protohost.exe "Z:$W/proto" yes
        wcheck "render replies a SharedBuffer" "render 6 bytes, read-only yes: 13 23 33 43 13 23 (none)" \
            ./protohost.exe "Z:$W/proto" yes
        wcheck "the plugin calls the host" "host emit 6 bytes: 13 23 33 43 13 23" \
            ./protohost.exe "Z:$W/proto" yes
        wcheck "openIsolated runs the plugin out of process" "render 6 bytes, read-only yes: 13 23 33 43 13 23 (none)" \
            ./iso.exe "Z:$W/proto" yes
        wcheck "the plugin calls the host out of process" "host emit 6 bytes: 13 23 33 43 13 23" \
            ./iso.exe "Z:$W/proto" yes
        wcheck "a crashed runner fails the call interrupted" "crash 0: IPC: the plugin runner exited or crashed during the call" \
            ./protorun.exe "Z:$W/proto" crash
        wcheck "the next call starts a new runner" "round 0: spice (none)" ./protorun.exe "Z:$W/proto" crash
        wcheck "a restart cap invalidates the connection" "round 4: nil (IPC: the plugin runner stopped too many times in a minute)" \
            ./protorun.exe "Z:$W/proto" crash
        wcheck "a copy tampered after load is refused by the runner" "the plugin copy failed verification" \
            ./protorun.exe "Z:$W/proto" tamper
        wcheck "closing the connection ends the runner" "closed" ./protorun.exe "Z:$W/proto" close
    else
        echo "SKIP plugin win64 runner: this host cannot build the win64 libRuntime"
    fi
else
    echo "SKIP plugin win64 runner: no wine"
fi

[ $rc = 0 ] && echo "--- plugin: pass ---" || echo "--- plugin: FAIL ---"
exit $rc
