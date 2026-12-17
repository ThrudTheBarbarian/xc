#!/bin/bash
# defer.sh — GPU blocks committed without the host waiting (#1322):
# tests/fixtures/par_defer.xc under XC_PAR=gpu gives its expected answers and
# reports runs not waited for; with XC_PAR_DEFER=0 the same answers and none;
# a deferred write is seen by the next block however much of the array each
# reads; and a GPU block that divides by zero, followed by printing and a
# divide by zero on the host, ends the program with status 70 and one message,
# naming the block's line (#1597), as the same program on the CPU does (one
# message from all its lanes, #1596). Skipped
# without a GPU. With XTC_LINUX_CUDA_HOST, the same checks run instead on that
# Linux host's CUDA device (built here for x86-64 Linux with the runtime
# compiled in, copied there and run), as cuda-park.sh does. With
# XTC_ANDROID_ADB (the adb to use), the same checks run on that Android device
# or emulator's Vulkan driver instead (#1547): built for Android with the
# runtime compiled in, pushed to /data/local/tmp and run there. With
# XTC_WIN_GPU_HOST (an ssh host with a PowerShell shell), they run on that
# Windows host's Vulkan driver (#1547): built for win64, copied to C:\xctmp
# and run there.
#
#   bash tests/par/defer.sh
#   XTC_LINUX_CUDA_HOST=<host> bash tests/par/defer.sh
#   XTC_ANDROID_ADB=<adb> bash tests/par/defer.sh
#   XTC_WIN_GPU_HOST=<host> bash tests/par/defer.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
ncd=
AD=${XTC_ANDROID_ADB:-}
if [ -n "$AD" ]; then
    for f in tests/fixtures/par_defer tests/par/defer/divzero; do
        timeout 900 "$XC" -q --par-style=cpu --no-runtime-lib -A android -O2 -H . -o "$W/$(basename $f)" $f.xc > "$W/b" 2>&1 \
            || { echo "FAIL defer: $f.xc does not build for Android"; head -3 "$W/b"; exit 1; }
    done
    RD=/data/local/tmp/xc-defer
    "$AD" shell "rm -rf $RD && mkdir -p $RD" > /dev/null 2>&1 || { echo "--- defer: skipped (no Android device) ---"; exit 0; }
    "$AD" push -q "$W/par_defer" "$W/divzero" "$RD/" || { echo "FAIL defer: push to the Android device"; exit 1; }
    "$AD" shell "cd $RD && chmod +x par_defer divzero && export XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_REPORT=1 XC_PAR_DEFER=1 &&
        timeout 600 ./par_defer > on.all 2>&1; echo \$? > on.rc;
        XC_PAR_DEFER=0 timeout 600 ./par_defer > off.all 2>&1; echo \$? > off.rc;
        XC_PAR_REPORT= timeout 600 ./divzero > z.out 2> z.err; echo \$? > z.rc" > /dev/null 2>&1
    for o in on.all on.rc off.all off.rc z.out z.err z.rc; do
        "$AD" pull -q "$RD/$o" "$W/$o" > /dev/null 2>&1 || { echo "FAIL defer: copy back $o from the Android device"; exit 1; }
    done
    "$AD" shell "rm -rf $RD" > /dev/null 2>&1
    grep -q 'Vulkan device is' "$W/on.all" || { echo "--- defer: skipped (no Vulkan device on the Android device) ---"; exit 0; }
    [ "$(tr -d '\r' < "$W/on.rc")" = 0 ] || { echo "FAIL defer (Android): the Vulkan run exited $(cat "$W/on.rc")"; fail=1; }
    grep -v '^par: ' "$W/on.all" > "$W/on"
    cmp -s "$W/on" tests/fixtures/par_defer.expected.out \
        || { echo "FAIL defer (Android): wrong answers under Vulkan"; diff tests/fixtures/par_defer.expected.out "$W/on" | head -8; fail=1; }
    nd=$(grep -c 'not waited for' "$W/on.all")
    [ "$nd" -gt 0 ] || { echo "FAIL defer (Android): no run was committed without waiting"; fail=1; }
    grep -v '^par: ' "$W/off.all" > "$W/off"
    cmp -s "$W/off" tests/fixtures/par_defer.expected.out || { echo "FAIL defer (Android): wrong answers with XC_PAR_DEFER=0"; fail=1; }
    grep -q 'not waited for' "$W/off.all" && { echo "FAIL defer (Android): XC_PAR_DEFER=0 still deferred"; fail=1; }
    [ "$(tr -d '\r' < "$W/z.rc")" = 70 ] || { echo "FAIL defer (Android): a GPU divide by zero exited $(cat "$W/z.rc"), not 70"; fail=1; }
    grep -q 'divzero.xc:20' "$W/z.err" || { echo "FAIL defer (Android): the divide-by-zero message does not name the block's line"; head -3 "$W/z.err"; fail=1; }
    [ "$(grep -c 'division by zero' "$W/z.err")" = 1 ] || { echo "FAIL defer (Android): not one divide-by-zero message"; head -4 "$W/z.err"; fail=1; }
    [ $fail -eq 0 ] && echo "--- defer: pass on Android ($nd runs not waited for) ---"
    exit $fail
fi
WH=${XTC_WIN_GPU_HOST:-}
if [ -n "$WH" ]; then
    SSHO="-o BatchMode=yes -o LogLevel=ERROR"
    for f in tests/fixtures/par_defer tests/par/defer/divzero tests/par/defer/alias; do
        timeout 900 "$XC" -q --no-runtime-lib -A win64 -O2 -H . -o "$W/$(basename $f).exe" $f.xc > "$W/b" 2>&1 \
            || { echo "FAIL defer: $f.xc does not build for win64"; head -3 "$W/b"; exit 1; }
    done
    RD='C:/xctmp/xc-defer.'$$
    ssh $SSHO "$WH" "New-Item -ItemType Directory -Force '$RD' | Out-Null" || { echo "--- defer: skipped (no Windows host $WH) ---"; exit 0; }
    scp $SSHO -q "$W/par_defer.exe" "$W/divzero.exe" "$W/alias.exe" "$WH:$RD/" || { echo "FAIL defer: copy to $WH"; exit 1; }
    # winrun <name> <exe> <env...>: <name>.out, <name>.err and <name>.rc in
    # $RD, the status 124 when it ran over ten minutes.
    winrun() {
        local name=$1 exe=$2 envs=""; shift 2
        for kv in "$@"; do envs="$envs\$env:${kv%%=*}='${kv#*=}'; "; done
        ssh $SSHO "$WH" "cd '$RD'; $envs\$p = Start-Process -FilePath .\\$exe -NoNewWindow -PassThru -RedirectStandardOutput $name.out -RedirectStandardError $name.err; \$null = \$p.Handle; if (-not \$p.WaitForExit(600000)) { \$p.Kill(); \$rc = 124 } else { \$rc = \$p.ExitCode }; Set-Content -Encoding ascii $name.rc \$rc"
    }
    # Vulkan waits unless deferring is asked for or learned (#1692).
    winrun on par_defer.exe XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_REPORT=1 XC_PAR_DEFER=1
    winrun off par_defer.exe XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_REPORT=1 XC_PAR_DEFER=0
    winrun z divzero.exe XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_DEFER=1
    # A deferred write seen by the next block however much of the array it
    # reads: eight runs against the CPU's answer, as below.
    winrun aref alias.exe XC_PAR=cpu
    for r in 1 2 3 4 5 6 7 8; do winrun a$r alias.exe XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_DEFER=1; done
    for o in on off z aref a1 a2 a3 a4 a5 a6 a7 a8; do
        for k in out err rc; do
            scp $SSHO -q "$WH:$RD/$o.$k" "$W/$o.$k" || { echo "FAIL defer: copy back $o.$k from $WH"; exit 1; }
            tr -d '\r' < "$W/$o.$k" > "$W/t" && mv "$W/t" "$W/$o.$k"
        done
    done
    ssh $SSHO "$WH" "Remove-Item -Recurse -Force '$RD' -ErrorAction SilentlyContinue" || true
    cat "$W/on.out" "$W/on.err" > "$W/on.all"
    cat "$W/off.out" "$W/off.err" > "$W/off.all"
    grep -q 'Vulkan device is' "$W/on.all" || { echo "--- defer: skipped (no Vulkan device on $WH) ---"; exit 0; }
    [ "$(cat "$W/on.rc")" = 0 ] || { echo "FAIL defer ($WH): the Vulkan run exited $(cat "$W/on.rc")"; fail=1; }
    grep -v '^par: ' "$W/on.out" > "$W/on"
    cmp -s "$W/on" tests/fixtures/par_defer.expected.out \
        || { echo "FAIL defer ($WH): wrong answers under Vulkan"; diff tests/fixtures/par_defer.expected.out "$W/on" | head -8; fail=1; }
    nd=$(grep -c 'not waited for' "$W/on.all")
    [ "$nd" -gt 0 ] || { echo "FAIL defer ($WH): no run was submitted without waiting on Vulkan"; fail=1; }
    [ "$(cat "$W/off.rc")" = 0 ] || { echo "FAIL defer ($WH): the run with XC_PAR_DEFER=0 exited $(cat "$W/off.rc")"; fail=1; }
    grep -v '^par: ' "$W/off.out" > "$W/off"
    cmp -s "$W/off" tests/fixtures/par_defer.expected.out || { echo "FAIL defer ($WH): wrong answers with XC_PAR_DEFER=0"; fail=1; }
    grep -q 'not waited for' "$W/off.all" && { echo "FAIL defer ($WH): XC_PAR_DEFER=0 still deferred"; fail=1; }
    [ "$(cat "$W/z.rc")" = 70 ] || { echo "FAIL defer ($WH): a GPU divide by zero exited $(cat "$W/z.rc"), not 70"; fail=1; }
    grep -q 'divzero.xc:20' "$W/z.err" || { echo "FAIL defer ($WH): the divide-by-zero message does not name the block's line"; head -3 "$W/z.err"; fail=1; }
    [ "$(grep -c 'division by zero' "$W/z.err")" = 1 ] || { echo "FAIL defer ($WH): not one divide-by-zero message"; head -4 "$W/z.err"; fail=1; }
    abad=0
    for r in 1 2 3 4 5 6 7 8; do cmp -s "$W/a$r.out" "$W/aref.out" || abad=$((abad + 1)); done
    [ $abad -eq 0 ] || { echo "FAIL defer ($WH): alias.xc differs from the CPU in $abad of 8 Vulkan runs"; fail=1; }
    [ $fail -eq 0 ] && echo "--- defer: pass on $WH ($nd runs not waited for) ---"
    exit $fail
fi
LH=${XTC_LINUX_CUDA_HOST:-}
if [ -n "$LH" ]; then
    SSHO="-o BatchMode=yes -o LogLevel=ERROR"
    for f in tests/fixtures/par_defer tests/par/defer/divzero; do
        timeout 900 "$XC" -q --par-style=cpu --no-runtime-lib -A x86_64 -O2 -H . -o "$W/$(basename $f)" $f.xc > "$W/b" 2>&1 \
            || { echo "FAIL defer: $f.xc does not build for x86-64 Linux"; head -3 "$W/b"; exit 1; }
    done
    RD=$(ssh $SSHO "$LH" 'mktemp -d /tmp/xc-defer.XXXXXX') || { echo "FAIL defer: no scratch dir on $LH"; exit 1; }
    scp $SSHO -q "$W/par_defer" "$W/divzero" "$LH:$RD/" || { echo "FAIL defer: copy to $LH"; exit 1; }
    ssh $SSHO "$LH" "cd $RD && export XC_PAR=gpu XC_PAR_GPU=cuda XC_PAR_REPORT=1 &&
        timeout 600 ./par_defer > on.all 2>&1; echo \$? > on.rc;
        XC_PAR_DEFER=0 timeout 600 ./par_defer > off.all 2>&1; echo \$? > off.rc;
        XC_PAR_REPORT= timeout 600 ./divzero > z.out 2> z.err; echo \$? > z.rc" || { echo "FAIL defer: the run on $LH"; exit 1; }
    scp $SSHO -q "$LH:$RD/*" "$W/" || { echo "FAIL defer: copy back from $LH"; exit 1; }
    ssh $SSHO "$LH" "rm -rf $RD"
    if ! grep -q 'par: CUDA device' "$W/on.all"; then
        nv=0; ssh $SSHO "$LH" 'nvidia-smi -L' 2>/dev/null | grep -q '^GPU ' && nv=1
        [ $nv = 1 ] && { echo "FAIL defer ($LH): the host has an NVIDIA card but the program found no CUDA device"; exit 1; }
        echo "--- defer: skipped (no CUDA device on $LH) ---"; exit 0
    fi
    [ "$(cat "$W/on.rc")" = 0 ] || { echo "FAIL defer ($LH): the CUDA run exited $(cat "$W/on.rc")"; fail=1; }
    grep -v '^par: ' "$W/on.all" > "$W/on"
    cmp -s "$W/on" tests/fixtures/par_defer.expected.out \
        || { echo "FAIL defer ($LH): wrong answers under CUDA"; diff tests/fixtures/par_defer.expected.out "$W/on" | head -8; fail=1; }
    nd=$(grep -c 'not waited for' "$W/on.all")
    [ "$nd" -gt 0 ] || { echo "FAIL defer ($LH): no run was committed without waiting on CUDA"; fail=1; }
    grep -v '^par: ' "$W/off.all" > "$W/off"
    cmp -s "$W/off" tests/fixtures/par_defer.expected.out || { echo "FAIL defer ($LH): wrong answers with XC_PAR_DEFER=0"; fail=1; }
    grep -q 'not waited for' "$W/off.all" && { echo "FAIL defer ($LH): XC_PAR_DEFER=0 still deferred"; fail=1; }
    [ "$(cat "$W/z.rc")" = 70 ] || { echo "FAIL defer ($LH): a GPU divide by zero exited $(cat "$W/z.rc"), not 70"; fail=1; }
    grep -q 'divzero.xc:20' "$W/z.err" || { echo "FAIL defer ($LH): the divide-by-zero message does not name the block's line"; head -3 "$W/z.err"; fail=1; }
    [ "$(grep -c 'division by zero' "$W/z.err")" = 1 ] || { echo "FAIL defer ($LH): not one divide-by-zero message"; head -4 "$W/z.err"; fail=1; }
    [ $fail -eq 0 ] && echo "--- defer: pass on $LH ($nd runs not waited for) ---"
    exit $fail
fi
timeout 900 "$XC" -q -O2 -H . -o "$W/d" tests/fixtures/par_defer.xc > "$W/b" 2>&1 \
    || { echo "FAIL defer: par_defer.xc does not build"; head -3 "$W/b"; exit 1; }
XC_PAR=gpu XC_PAR_REPORT=1 timeout 600 "$W/d" > "$W/gpu.all" 2>&1; rc=$?
grep -v '^par: ' "$W/gpu.all" > "$W/gpu"
if ! grep -q 'items on the GPU' "$W/gpu.all"; then
    echo "--- defer: skipped (no GPU ran) ---"; exit 0
fi
[ $rc -eq 0 ] || { echo "FAIL defer: the GPU run exited $rc"; fail=1; }
cmp -s "$W/gpu" tests/fixtures/par_defer.expected.out \
    || { echo "FAIL defer: wrong answers under XC_PAR=gpu"; diff tests/fixtures/par_defer.expected.out "$W/gpu" | head -8; fail=1; }
nd=$(grep -c 'not waited for' "$W/gpu.all")
if [ "$PLAT" = osx ]; then
    [ "$nd" -gt 0 ] || { echo "FAIL defer: no run was committed without waiting on Metal"; fail=1; }
fi
# CUDA, where there is one: the same answers, and runs not waited for.
if grep -q 'is cuda:' "$W/gpu.all"; then
    XC_PAR=gpu XC_PAR_GPU=cuda XC_PAR_REPORT=1 timeout 600 "$W/d" > "$W/cuda.all" 2>&1; crc=$?
    grep -v '^par: ' "$W/cuda.all" > "$W/cuda"
    [ $crc -eq 0 ] || { echo "FAIL defer: the CUDA run exited $crc"; fail=1; }
    cmp -s "$W/cuda" tests/fixtures/par_defer.expected.out \
        || { echo "FAIL defer: wrong answers under CUDA"; diff tests/fixtures/par_defer.expected.out "$W/cuda" | head -8; fail=1; }
    ncd=$(grep -c 'not waited for' "$W/cuda.all")
    [ "$ncd" -gt 0 ] || { echo "FAIL defer: no run was committed without waiting on CUDA"; fail=1; }
    nd=$((nd + ncd))
fi
XC_PAR=gpu XC_PAR_DEFER=0 XC_PAR_REPORT=1 timeout 600 "$W/d" > "$W/off.all" 2>&1
grep -v '^par: ' "$W/off.all" > "$W/off"
cmp -s "$W/off" tests/fixtures/par_defer.expected.out || { echo "FAIL defer: wrong answers with XC_PAR_DEFER=0"; fail=1; }
grep -q 'not waited for' "$W/off.all" && { echo "FAIL defer: XC_PAR_DEFER=0 still deferred"; fail=1; }
# A block reading half an array, a deferred block writing all of it, then a
# block reading the half again: the last must see the write. The runs were
# not ordered when the GPU saw the array through buffers of two lengths; the
# failure came and went, so the program runs eight times.
timeout 900 "$XC" -q -O2 -H . -o "$W/a" tests/par/defer/alias.xc > "$W/ab" 2>&1 \
    || { echo "FAIL defer: alias.xc does not build"; head -3 "$W/ab"; exit 1; }
XC_PAR=cpu timeout 600 "$W/a" > "$W/a.ref" 2>&1
abad=0
for r in 1 2 3 4 5 6 7 8; do
    XC_PAR=gpu XC_PAR_DEFER=1 timeout 600 "$W/a" > "$W/a.out" 2>&1
    cmp -s "$W/a.out" "$W/a.ref" || abad=$((abad + 1))
done
[ $abad -eq 0 ] || { echo "FAIL defer: alias.xc differs from the CPU in $abad of 8 GPU runs"; fail=1; }
timeout 900 "$XC" -q -O2 -H . -o "$W/z" tests/par/defer/divzero.xc > "$W/zb" 2>&1 \
    || { echo "FAIL defer: divzero.xc does not build"; head -3 "$W/zb"; exit 1; }
# Vulkan, where there is a device: the same answers, and no run deferred
# unless XC_PAR_DEFER=1 asks (#1547: it lost on every device measured); then
# runs not waited for (#1417: each pending run in a frame of driver-owned
# buffers, so any Vulkan device can: discrete, integrated, the Pi 5's V3D).
nvd=
if [ "$PLAT" = linux ]; then
    XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_REPORT=1 timeout 600 "$W/d" > "$W/vkdef.all" 2>&1
    XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_DEFER=1 XC_PAR_REPORT=1 timeout 600 "$W/d" > "$W/vk.all" 2>&1; vrc=$?
    if grep -q 'par: Vulkan device is' "$W/vk.all"; then
        grep -v '^par: ' "$W/vkdef.all" > "$W/vkdef"
        cmp -s "$W/vkdef" tests/fixtures/par_defer.expected.out || { echo "FAIL defer: wrong answers under Vulkan"; fail=1; }
        grep -q 'not waited for' "$W/vkdef.all" && { echo "FAIL defer: a Vulkan run deferred without XC_PAR_DEFER=1"; fail=1; }
        grep -v '^par: ' "$W/vk.all" > "$W/vk"
        [ $vrc -eq 0 ] || { echo "FAIL defer: the Vulkan run exited $vrc"; fail=1; }
        cmp -s "$W/vk" tests/fixtures/par_defer.expected.out \
            || { echo "FAIL defer: wrong answers under Vulkan"; diff tests/fixtures/par_defer.expected.out "$W/vk" | head -8; fail=1; }
        nvd=$(grep -c 'not waited for' "$W/vk.all")
        [ "$nvd" -gt 0 ] || { echo "FAIL defer: no run was submitted without waiting on Vulkan with XC_PAR_DEFER=1"; fail=1; }
        nd=$((nd + nvd))
        XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_DEFER=0 XC_PAR_REPORT=1 timeout 600 "$W/d" > "$W/vkoff.all" 2>&1
        grep -v '^par: ' "$W/vkoff.all" > "$W/vkoff"
        cmp -s "$W/vkoff" tests/fixtures/par_defer.expected.out || { echo "FAIL defer: wrong answers under Vulkan with XC_PAR_DEFER=0"; fail=1; }
        grep -q 'not waited for' "$W/vkoff.all" && { echo "FAIL defer: XC_PAR_DEFER=0 still deferred on Vulkan"; fail=1; }
    fi
fi
for api in "" ${ncd:+cuda} ${nvd:+vulkan} cpu; do
    if [ "$api" = cpu ]; then
        XC_PAR=cpu timeout 600 "$W/z" > "$W/z.out" 2> "$W/z.err"; zrc=$?
    else
        # Vulkan defers only when asked (#1547): the deferred run's report.
        env XC_PAR=gpu XC_PAR_GPU=$api $([ "$api" = vulkan ] && echo XC_PAR_DEFER=1) timeout 600 "$W/z" > "$W/z.out" 2> "$W/z.err"; zrc=$?
    fi
    [ $zrc -eq 70 ] || { echo "FAIL defer: a divide by zero in the block exited $zrc, not 70 ${api:+($api)}"; fail=1; }
    grep -q 'divzero.xc:20' "$W/z.err" || { echo "FAIL defer: the divide-by-zero message does not name the block's line ${api:+($api)}"; head -3 "$W/z.err"; fail=1; }
    [ "$(grep -c 'division by zero' "$W/z.err")" = 1 ] || { echo "FAIL defer: not one divide-by-zero message ${api:+($api)}"; head -4 "$W/z.err"; fail=1; }
done
[ $fail -eq 0 ] && echo "--- defer: pass ($nd runs not waited for) ---"
exit $fail
