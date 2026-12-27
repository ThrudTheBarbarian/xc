#!/bin/bash
# cpu-only.sh — --par-devices=cpu (#1995): every par block on the CPU's
# threads, whatever the environment says.
#
#   prog     a written block and a loop the compiler lifts, built with the
#            option: no SPIR-V or PTX kernel in the binary; run with XC_PAR=gpu,
#            XC_PAR_REMOTE and --xc-par=gpu, it gives the right answer and,
#            under strace where there is one, opens no GPU driver library and
#            connects no socket
#   inline   the same with --no-runtime-lib: the runtime compiled into the
#            program has no GPU or remote back end, so none of the names a GPU
#            driver or the remote client is found by is in the binary (the
#            build without the option has them)
#   lib      an --emit-lib library built with the option: its interface says
#            "parDevices": "cpu"; a client built WITHOUT the option takes the
#            lock from it and stays on the CPU the same way
#
# On x86-64 Linux (strace checks when strace is installed) and arm64 macOS
# (the build checks and the answers).
#
#   bash tests/par/cpu-only.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) PLAT=osx; ARCH=arm64; LX=.dylib ;;
    Linux-x86_64) PLAT=linux; ARCH=x86_64; LX=.so ;;
    *) echo "--- cpu-only: skipped (host) ---"; exit 0 ;;
esac
ROOT=$(pwd)
XC=${XC:-bin/$PLAT/xcc-xc}
case "$XC" in /*) ;; *) XC="$ROOT/$XC" ;; esac
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
bad() { echo "  FAIL: $*"; fail=1; }

cat > "$W/prog.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
#define N (256 * 1024)
float a[N];
float b[N];
i32 main(void)
{
    par fill
        {
        for (u32 i in 0..N)
            a[i] = (float)i * 0.5f;
        }
    Array* on = Par.ranOn("fill");
    Stdio.printf("on=%s\n", on.count() > (u32)0 ? ((String*)on.get((u32)0)).cString() : "-");
    for (u32 i in 0..N)
        b[i] = a[i] + 1.0f;
    double s = 0.0;
    for (u32 i in 0..N)
        s = s + (double)b[i];
    Stdio.printf("%.0f\n", s);
    return 0;
}
XC
WANT=17180065792

# A binary's embedded kernels: SPIR-V modules, PTX text and the runtime's own
# kernel sections.
kernels() { LC_ALL=C grep -c -a -E 'spirv=[0-9]+|\.version [0-9]+\.[0-9]+|// xcpar (msl|ptx|wgsl|spirv)' "$1"; }

# The run, with every setting that would choose another device.
run() {   # run <dir> <exe>
    ( cd "$1" && XC_PAR=gpu XC_PAR_REMOTE=127.0.0.1:1 XC_PAR_POOL=1 LD_LIBRARY_PATH=. \
        perl -e 'alarm 120; exec @ARGV' "./$2" --xc-par=gpu 2>&1 )
}
traced() {   # traced <dir> <exe> — the files opened and the sockets connected
    ( cd "$1" && XC_PAR=gpu XC_PAR_REMOTE=127.0.0.1:1 XC_PAR_POOL=1 LD_LIBRARY_PATH=. \
        perl -e 'alarm 120; exec @ARGV' strace -f -qq -e trace=openat,connect -o trace.txt "./$2" --xc-par=gpu > /dev/null 2>&1 )
    grep -E 'libvulkan|libcuda|nvcuda|connect\(' "$1/trace.txt" | head -3
}

echo "== a program built with --par-devices=cpu"
mkdir -p "$W/p"
if "$XC" -q -O2 -A $ARCH -H . --par-devices=cpu -o "$W/p/prog" "$W/prog.xc" > "$W/p/b" 2>&1; then
    k=$(kernels "$W/p/prog"); [ "$k" = 0 ] || bad "the program carries $k GPU kernel marker(s)"
    out=$(run "$W/p" prog); got=$(printf '%s\n' "$out" | tail -1)
    [ "$got" = "$WANT" ] || bad "gives '$got', want $WANT"
    printf '%s\n' "$out" | grep -qx 'on=cpu' || bad "the block did not run on the CPU: $(printf '%s' "$out" | grep '^on=')"
    if [ $PLAT = linux ] && command -v strace > /dev/null 2>&1; then
        t=$(traced "$W/p" prog); [ -z "$t" ] || bad "with XC_PAR=gpu it still reached a device: $t"
    fi
else
    bad "does not build: $(head -3 "$W/p/b")"
fi

echo "== with the runtime compiled in (--no-runtime-lib): no GPU or remote code at all"
# The names a GPU driver or the remote client is found by: the build
# without --par-devices=cpu carries them, the build with it none.
backends() { LC_ALL=C grep -c -a -E 'libvulkan|libcuda|nvcuda|MTLCreateSystemDefaultDevice|XC_PAR_REMOTE' "$1"; }
mkdir -p "$W/s"
if "$XC" -q -O2 -A $ARCH -H . --no-runtime-lib -o "$W/s/plain" "$W/prog.xc" > "$W/s/b0" 2>&1 \
   && "$XC" -q -O2 -A $ARCH -H . --no-runtime-lib --par-devices=cpu -o "$W/s/prog" "$W/prog.xc" > "$W/s/b" 2>&1; then
    [ "$(backends "$W/s/plain")" != 0 ] || bad "the plain --no-runtime-lib build has no back-end names to look for"
    n=$(backends "$W/s/prog"); [ "$n" = 0 ] || bad "the program still carries $n back-end name(s)"
    k=$(kernels "$W/s/prog"); [ "$k" = 0 ] || bad "the program carries $k GPU kernel marker(s)"
    out=$(run "$W/s" prog); got=$(printf '%s\n' "$out" | tail -1)
    [ "$got" = "$WANT" ] || bad "gives '$got', want $WANT"
    printf '%s\n' "$out" | grep -qx 'on=cpu' || bad "the block did not run on the CPU: $(printf '%s' "$out" | grep '^on=')"
else
    bad "does not build: $(head -3 "$W/s/b0" "$W/s/b" 2>/dev/null)"
fi

echo "== a library built with --par-devices=cpu, and a client built without it"
mkdir -p "$W/l"
cat > "$W/l/cpulib.xc" <<'XC'
#import "Par.xc"
class Fill
    {
    static void into(float* a, u32 n)
        {
        par lfill
            {
            for (u32 i in 0..n)
                a[i] = (float)i * 0.5f;
            }
        }
    }
XC
cat > "$W/l/client.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
#import <CpuLib>
#define N (256 * 1024)
float a[N];
float b[N];
i32 main(void)
{
    Fill.into(&a[0], (u32)N);
    Array* on = Par.ranOn("lfill");
    Stdio.printf("on=%s\n", on.count() > (u32)0 ? ((String*)on.get((u32)0)).cString() : "-");
    for (u32 i in 0..N)
        b[i] = a[i] + 1.0f;
    double s = 0.0;
    for (u32 i in 0..N)
        s = s + (double)b[i];
    Stdio.printf("%.0f\n", s);
    return 0;
}
XC
if ( cd "$W/l" && "$XC" -q -A $ARCH -H "$ROOT" --emit-lib --par-devices=cpu -o "libCpuLib$LX" cpulib.xc ) > "$W/l/b" 2>&1; then
    LC_ALL=C grep -a -q '"parDevices":"cpu"' "$W/l/libCpuLib$LX" || bad "the library's interface does not say \"parDevices\": \"cpu\""
    if ( cd "$W/l" && "$XC" -q -O2 -A $ARCH -H "$ROOT" -L . -o client client.xc ) > "$W/l/c" 2>&1; then
        k=$(kernels "$W/l/client"); [ "$k" = 0 ] || bad "the client carries $k GPU kernel marker(s)"
        out=$(run "$W/l" client); got=$(printf '%s\n' "$out" | tail -1)
        [ "$got" = "$WANT" ] || bad "the client gives '$got', want $WANT"
        printf '%s\n' "$out" | grep -qx 'on=cpu' || bad "the library's block did not run on the CPU: $(printf '%s' "$out" | grep '^on=')"
        if [ $PLAT = linux ] && command -v strace > /dev/null 2>&1; then
            t=$(traced "$W/l" client); [ -z "$t" ] || bad "the client with XC_PAR=gpu still reached a device: $t"
        fi
    else
        bad "the client does not build: $(head -3 "$W/l/c")"
    fi
else
    bad "the library does not build: $(head -3 "$W/l/b")"
fi
echo "--- cpu-only: $([ $fail = 0 ] && echo pass || echo FAIL) ---"
exit $fail
