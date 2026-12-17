#!/bin/sh
# selfhost-lib.sh — the cross-module story on the self-hosted Linux path: build a
# shared library and an app that `#import <Lib>`s it, with no Linux toolchain
# anywhere, and check the pair runs on Linux.
#
# This exercises the parts a static executable never touches: the `.xtc.iface`
# section the importer reads, DT_NEEDED, the GOT thunks, DT_RUNPATH $ORIGIN, and
# PT_PHDR/PT_INTERP (without which ld.so dies before it can even report why).
#
# The Linux host is XTC_LINUX_HOST (set in build.env).
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
cd "$(dirname "$0")/../.."
ROOT=$(pwd)

HOST="${XTC_LINUX_HOST:-}"
[ -x bin/$XC_PLAT/xcc ] || { echo "build first: make"; exit 1; }
# Run on $XTC_LINUX_HOST over ssh, or here on an x86-64 Linux host that names
# none (a gate's Linux leg).
. "$ROOT/tests/linux-host.sh"
linux_host_ok || { echo "selfhost-lib: SKIP (no Linux host '$HOST')"; exit 0; }

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
# A program that links an xc library shares its runtime, libRuntime (#1642):
# the x86-64 Linux one, from this tree or built into a home of its own when
# the tree has none (a gate tree builds only its host's), and copied beside
# the programs on the host.
BIN=$ROOT/bin/$XC_PLAT; TMP=$W
. "$ROOT/tests/crossmod/row-home.sh"
XH=$(homefor x86_64) || { echo "selfhost-lib: SKIP (this host cannot build the x86-64 Linux libRuntime)"; exit 0; }
RTL=$(rowlib x86_64)
cat > "$W/Greeter.xc" <<'EOF'
class Greeter
{
    static i32 triple(i32 n) { return n * 3; }
}
EOF
cat > "$W/app.xc" <<'EOF'
#import <Greeter>
#import "Stdio.xc"
void main(void)
{
    Stdio.printf("triple(14)=%d\n", Greeter.triple(14));
}
EOF
# A second library exercising what a static method does not: a heap-allocated
# instance, instance methods through the vtable, and ARC across the boundary.
cat > "$W/Counter.xc" <<'EOF'
class Counter
{
    i32 n;
    void bump(i32 by)   { n = n + by; }
    i32  value(void)    { return n; }
    static Counter* make(void) { return new Counter(); }
}
EOF
cat > "$W/app2.xc" <<'EOF'
#import <Counter>
#import "Stdio.xc"
void main(void)
{
    Counter* c = Counter.make();
    c.bump(20);
    c.bump(22);
    Stdio.printf("count=%d\n", c.value());
}
EOF

fail=0
check() {   # check <name> <expected> <got>
    printf '  %-46s' "$1"
    if [ "$2" = "$3" ]; then echo "ok"; else echo "FAIL (got '$3', want '$2')"; fail=1; fi
}

cd "$W"
libout=$("$ROOT"/bin/$XC_PLAT/xcc -A x86_64 -H "$XH" --self-host --emit-lib Greeter.xc -o libGreeter.so 2>&1)
appout=$("$ROOT"/bin/$XC_PLAT/xcc -A x86_64 -H "$XH" --self-host -L. app.xc -o app 2>&1)

# Built in-house: the file is there and nothing ran clang (a failed in-house
# link fails the build; --no-self-host is the only way to clang).
inhouse() { [ -f "$1" ] && case "$2" in *clang*) false ;; *) true ;; esac && echo yes || echo no; }
lib_sh=$(inhouse libGreeter.so "$libout")
app_sh=$(inhouse app "$appout")
check "library built without clang"  yes "$lib_sh"
check "app built without clang"      yes "$app_sh"

libout2=$("$ROOT"/bin/$XC_PLAT/xcc -A x86_64 -H "$XH" --self-host --emit-lib Counter.xc -o libCounter.so 2>&1)
appout2=$("$ROOT"/bin/$XC_PLAT/xcc -A x86_64 -H "$XH" --self-host -L. app2.xc -o app2 2>&1)
lib2_sh=$(inhouse libCounter.so "$libout2")
app2_sh=$(inhouse app2 "$appout2")
check "class library built without clang" yes "$lib2_sh"
check "class app built without clang"     yes "$app2_sh"

# A private directory on the host, removed after. $ORIGIN is that directory,
# so the run finds these libraries and no other run's (a libRuntime left in
# /tmp itself was found first).
RD=$(on 'mktemp -d /tmp/xc-shlib.XXXXXX') || { echo "selfhost-lib: no scratch dir on $HOST"; exit 1; }
put "$RD" libGreeter.so app libCounter.so app2 "$RTL" || { echo "selfhost-lib: scp failed"; exit 1; }
# No LD_LIBRARY_PATH: DT_RUNPATH $ORIGIN has to do the work.
got=$(on "cd $RD && chmod +x app && ./app" 2>/dev/null) || true
check "app resolves the library and runs" "triple(14)=42" "$got"
got=$(on "cd $RD && chmod +x app2 && ./app2" 2>/dev/null) || true
check "heap + vtable + ARC across the .so" "count=42" "$got"

on "rm -rf $RD" 2>/dev/null || true
[ $fail = 0 ] && echo "selfhost-lib: all ok" || echo "selfhost-lib: FAILURES"
exit $fail
