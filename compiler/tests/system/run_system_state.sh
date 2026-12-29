#!/bin/bash
# run_system_state.sh — SystemState (#2113, #2109): the machine's state as the
# platform reports it, the GPUs through par, and the change notification.
#
#   S1  idleSeconds: -1 (unknown) or whole seconds that grow while nothing is
#       typed; known on macOS
#   S2  power: fields in range; known on macOS and Linux; on Linux agrees
#       with /sys/class/power_supply
#   S3  thermal: a ThermalState value; known on macOS; on Linux agrees with
#       the thermal zones against their trip points
#   S4  gpus: the GPUs par's worker set names (matching Par.gpuIdentity()),
#       memory in range; none with XC_PAR_WORKERS=cpu
#   S5  the change notification, headlessly, with a fake source (notify.xc)
#   S6  Linux only: the session bus (a fake D-Bus idle service, no DISPLAY),
#       and X11 under Xvfb where it is installed
#
# XC names the compiler (default: $XCC, bin/osx/xcc-xc or bin/linux/xcc).
set -u
cd "$(dirname "$0")/../.." || exit 1
if [ -z "${XC:-}" ]; then
    if [ -n "${XCC:-}" ]; then XC="$XCC"
    elif [ "$(uname -s)" = Darwin ]; then XC=bin/osx/xcc-xc
    else XC=bin/linux/xcc; fi
fi
[ -x "$XC" ] || { echo "== system-state: FAILED: $XC is not built =="; exit 1; }

work=$(mktemp -d /tmp/xc-system-state.XXXXXX)
pids=""
cleanup() {
    for p in $pids; do kill "$p" 2>/dev/null; done
    rm -rf "$work"
}
trap cleanup EXIT

OS=$(uname -s)
fail=0
ok() { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fail=1; }
check() { if [ "$2" = 1 ]; then ok "$1"; else bad "$1"; fi; }
isint() {
    case "$1" in
        ''|*[!0-9-]*) return 1 ;;
        -*) case "${1#-}" in ''|*[!0-9]*) return 1 ;; esac ;;
    esac
    return 0
}
field() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -1; }

"$XC" -q -H . -o "$work/system_state" tests/system/system_state.xc || { echo "== system-state: system_state.xc does not build =="; exit 1; }
"$XC" -q -H . -o "$work/notify" tests/system/notify.xc || { echo "== system-state: notify.xc does not build =="; exit 1; }

run_state() { env -u XC_PAR_WORKERS "$work/system_state" 2>&1; }

out=$(run_state)
[ -n "$out" ] || { echo "== system-state: system_state printed nothing =="; exit 1; }

# ── S1 idle ─────────────────────────────────────────────────────────────────
idle=$(field "$out" idle)
check "idle is a whole number" "$(isint "$idle" && echo 1 || echo 0)"
check "idle is -1 or non-negative" "$([ "$idle" -ge -1 ] && echo 1 || echo 0)"
if [ "$OS" = Darwin ]; then
    check "macOS: idle is known" "$([ "$idle" -ge 0 ] && echo 1 || echo 0)"
fi
if [ "$idle" -ge 0 ]; then
    grew=0
    cur=$idle
    tries=0
    while [ $tries -lt 4 ]; do
        sleep 1.3
        n2=$(field "$(run_state)" idle)
        if isint "$n2" && [ "$n2" -ge 0 ]; then
            if [ "$n2" -ge $((cur + 1)) ]; then grew=1; break; fi
            cur=$n2 # the user was active: start again from this reading
        fi
        tries=$((tries + 1))
    done
    check "idle grows while nothing is typed" "$grew"
else
    echo "  skip idle growth: idle is unknown here"
fi

# ── S2 power ────────────────────────────────────────────────────────────────
pw=$(field "$out" power)
read -r pknown ponmains phasbatt pcharging ppct pleft <<< "$pw"
check "power: known is 0 or 1" "$([ "$pknown" = 0 ] || [ "$pknown" = 1 ] && echo 1 || echo 0)"
if [ "$pknown" = 1 ]; then
    check "power: onMains, hasBattery, charging are 0 or 1" \
          "$([ "$ponmains" -le 1 ] && [ "$phasbatt" -le 1 ] && [ "$pcharging" -le 1 ] && echo 1 || echo 0)"
    check "power: charging needs a battery" "$([ "$pcharging" = 1 ] && [ "$phasbatt" = 0 ] && echo 0 || echo 1)"
    check "power: percent is -1 or 0..100" "$([ "$ppct" -ge -1 ] && [ "$ppct" -le 100 ] && echo 1 || echo 0)"
    check "power: secondsLeft is -1 or more" "$([ "$pleft" -ge -1 ] && echo 1 || echo 0)"
fi
if [ "$OS" = Darwin ]; then
    check "macOS: power is known" "$([ "$pknown" = 1 ] && echo 1 || echo 0)"
elif [ "$OS" = Linux ] && [ -d /sys/class/power_supply ]; then
    check "Linux: power is known" "$([ "$pknown" = 1 ] && echo 1 || echo 0)"
    if [ "$pknown" = 1 ]; then
        hasmains=0; mainsOn=0; hasbatt=0; capcount=0; capval=0
        for d in /sys/class/power_supply/*; do
            [ -d "$d" ] || continue
            t=$(cat "$d/type" 2>/dev/null | tr -d '\n')
            case "$t" in
                Mains)
                    hasmains=1
                    [ "$(cat "$d/online" 2>/dev/null | tr -d '\n')" = 1 ] && mainsOn=1 ;;
                Battery)
                    hasbatt=1
                    c=$(cat "$d/capacity" 2>/dev/null | tr -d '\n')
                    if isint "$c"; then capcount=$((capcount + 1)); capval=$c; fi ;;
            esac
        done
        if [ $hasmains = 1 ]; then wantmains=$mainsOn
        elif [ $hasbatt = 1 ]; then wantmains=0
        else wantmains=1; fi
        check "Linux power: onMains agrees with sysfs" "$([ "$ponmains" = "$wantmains" ] && echo 1 || echo 0)"
        check "Linux power: hasBattery agrees with sysfs" "$([ "$phasbatt" = "$hasbatt" ] && echo 1 || echo 0)"
        if [ $hasbatt = 1 ] && [ $capcount = 1 ]; then
            check "Linux power: percent agrees with capacity" "$([ "$ppct" = "$capval" ] && echo 1 || echo 0)"
        fi
    fi
fi

# ── S3 thermal ──────────────────────────────────────────────────────────────
th=$(field "$out" thermal)
check "thermal is -1 or 0..3" "$(isint "$th" && [ "$th" -ge -1 ] && [ "$th" -le 3 ] && echo 1 || echo 0)"
if [ "$OS" = Darwin ]; then
    check "macOS: thermal is known" "$([ "$th" -ge 0 ] && echo 1 || echo 0)"
elif [ "$OS" = Linux ]; then
    # the same mapping the library documents: critical trip critical; highest
    # passive or active trip serious; within 10 C below that fair; nominal below
    want=-1
    for z in /sys/class/thermal/thermal_zone*; do
        [ -d "$z" ] || continue
        temp=$(cat "$z/temp" 2>/dev/null | tr -d '\n')
        isint "$temp" || continue
        crit=0; high=0
        for f in "$z"/trip_point_*_temp; do
            [ -f "$f" ] || continue
            t=$(cat "$f" 2>/dev/null | tr -d '\n')
            isint "$t" || continue
            [ "$t" -le 0 ] && continue
            ty=$(cat "${f%_temp}_type" 2>/dev/null | tr -d '\n\r ')
            if [ "$ty" = critical ]; then
                if [ $crit = 0 ] || [ "$t" -lt $crit ]; then crit=$t; fi
            else
                if [ "$t" -gt $high ]; then high=$t; fi
            fi
        done
        [ $crit = 0 ] && [ $high = 0 ] && continue
        sev=0
        if [ $crit -gt 0 ] && [ "$temp" -ge $crit ]; then sev=3
        elif [ $high -gt 0 ] && [ "$temp" -ge $high ]; then sev=2
        elif [ $high -gt 0 ] && [ "$temp" -ge $((high - 10000)) ]; then sev=1
        fi
        [ $sev -gt $want ] && want=$sev
    done
    check "Linux thermal: agrees with the thermal zones ($want)" "$([ "$th" = "$want" ] && echo 1 || echo 0)"
fi

# ── S4 gpus ─────────────────────────────────────────────────────────────────
check_gpus() { # <output> <default|cpu>
    local o=$1 mode=$2
    local pargpu gn cnt
    pargpu=$(field "$o" pargpu)
    gn=$(field "$o" gpus)
    printf '%s\n' "$o" | awk -F'\t' '$1 == "gpu"' > "$work/gpus.txt"
    cnt=$(wc -l < "$work/gpus.txt" | tr -d ' ')
    check "gpus: count $gn matches the $cnt entries" "$([ "$gn" = "$cnt" ] && echo 1 || echo 0)"
    local good=1
    while IFS=$'\t' read -r tag total free remote name; do
        case "$name" in
            cuda:*|vulkan:*|metal:*|remote:*) ;;
            *) good=0 ;;
        esac
        isint "$total" && [ "$total" -ge 0 ] || good=0
        isint "$free" && [ "$free" -ge 0 ] || good=0
        if [ "$free" -gt 0 ] && [ "$total" -lt "$free" ]; then good=0; fi
        if [ "$remote" = 1 ]; then
            case "$name" in remote:*) ;; *) good=0 ;; esac
        else
            case "$name" in remote:*) good=0 ;; esac
        fi
    done < "$work/gpus.txt"
    check "gpus: names are par's, memory in range" "$good"
    if [ "$mode" = cpu ]; then
        check "gpus: none with XC_PAR_WORKERS=cpu" "$([ "$gn" = 0 ] && echo 1 || echo 0)"
    elif [ -n "$pargpu" ]; then
        check "gpus: par's own GPU ($pargpu) is listed" \
              "$(awk -F'\t' -v n="$pargpu" '$5 == n { f = 1 } END { exit f ? 0 : 1 }' "$work/gpus.txt" && echo 1 || echo 0)"
    fi
}
check_gpus "$out" default
check_gpus "$(XC_PAR_WORKERS=cpu "$work/system_state" 2>&1)" cpu
if "$XC" -q -H . --par-devices=cpu -o "$work/system_state_cpu" tests/system/system_state.xc 2>/dev/null; then
    co=$(env -u XC_PAR_WORKERS "$work/system_state_cpu" 2>&1)
    check "gpus: none built with --par-devices=cpu" "$([ "$(field "$co" gpus)" = 0 ] && echo 1 || echo 0)"
fi

# ── S5 the change notification ──────────────────────────────────────────────
nout=$("$work/notify" 2>&1)
printf '%s\n' "$nout" | sed 's/^/  /'
check "the notification (fake source): notify.xc passes" "$(printf '%s\n' "$nout" | grep -q '^PASS notify' && echo 1 || echo 0)"

# ── S6 Linux: the session bus and X11 ───────────────────────────────────────
if [ "$OS" = Linux ]; then
    if command -v dbus-daemon >/dev/null 2>&1 && python3 -c 'import dbus, gi' >/dev/null 2>&1; then
        b="$work/bus"
        mkdir -p "$b"
        dbus-daemon --session --address="unix:path=$b/bus" --fork --print-pid=1 > "$b/pid" 2>/dev/null
        bpid=$(cat "$b/pid" 2>/dev/null)
        [ -n "$bpid" ] && pids="$pids $bpid"
        addr="unix:path=$b/bus"
        echo 12345678 > "$b/idle"
        for mode in gnome screen; do
            FAKE_IDLE_FILE="$b/idle" DBUS_SESSION_BUS_ADDRESS="$addr" python3 tests/system/fake_idle.py "$mode" > "$b/svc.log" 2>&1 &
            sp=$!
            n=0
            while [ $n -lt 50 ] && ! grep -q ready "$b/svc.log" 2>/dev/null; do sleep 0.1; n=$((n + 1)); done
            got=$(field "$(env -u DISPLAY DBUS_SESSION_BUS_ADDRESS="$addr" XC_PAR_WORKERS=cpu "$work/system_state" 2>&1)" idle)
            if [ "$mode" = gnome ]; then
                check "session bus (GNOME IdleMonitor, ms): 12345 s" "$([ "$got" = 12345 ] && echo 1 || echo 0)"
            else
                check "session bus (ScreenSaver, s): 12345678 s" "$([ "$got" = 12345678 ] && echo 1 || echo 0)"
            fi
            kill "$sp" 2>/dev/null
            wait "$sp" 2>/dev/null
            sleep 0.3
        done
        got=$(field "$(env -u DISPLAY DBUS_SESSION_BUS_ADDRESS="$addr" XC_PAR_WORKERS=cpu "$work/system_state" 2>&1)" idle)
        check "session bus with no idle service: -1" "$([ "$got" = -1 ] && echo 1 || echo 0)"
        [ -n "$bpid" ] && kill "$bpid" 2>/dev/null
    else
        echo "  skip session bus: no dbus-daemon or python3 dbus module"
    fi
    if command -v Xvfb >/dev/null 2>&1; then
        disp=":$(( 70 + $$ % 20 ))"
        Xvfb "$disp" -screen 0 640x480x24 > "$work/xvfb.log" 2>&1 &
        xp=$!
        pids="$pids $xp"
        sleep 1
        got=$(field "$(env -u DBUS_SESSION_BUS_ADDRESS DISPLAY="$disp" XC_PAR_WORKERS=cpu "$work/system_state" 2>&1)" idle)
        check "X11 (Xvfb): idle is known" "$(isint "$got" && [ "$got" -ge 0 ] && echo 1 || echo 0)"
        # Synthetic input resets the idle time (the XTEST extension, through ctypes).
        if python3 -c 'import ctypes; ctypes.CDLL("libXtst.so.6"); ctypes.CDLL("libX11.so.6")' >/dev/null 2>&1; then
            sleep 1.2
            DISPLAY="$disp" python3 - <<'EOF' >/dev/null 2>&1
import ctypes
x = ctypes.CDLL("libX11.so.6")
t = ctypes.CDLL("libXtst.so.6")
x.XOpenDisplay.restype = ctypes.c_void_p
x.XOpenDisplay.argtypes = [ctypes.c_char_p]
d = x.XOpenDisplay(None)
t.XTestFakeMotionEvent.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_ulong]
t.XTestFakeMotionEvent(d, -1, 100, 100, 0)
t.XTestFakeMotionEvent(d, -1, 120, 100, 0)
x.XFlush.argtypes = [ctypes.c_void_p]
x.XFlush(d)
EOF
            got=$(field "$(env -u DBUS_SESSION_BUS_ADDRESS DISPLAY="$disp" XC_PAR_WORKERS=cpu "$work/system_state" 2>&1)" idle)
            check "X11 (Xvfb): idle resets on synthetic input" "$(isint "$got" && [ "$got" -ge 0 ] && [ "$got" -le 1 ] && echo 1 || echo 0)"
        else
            echo "  skip idle reset: no libXtst/libX11 for ctypes"
        fi
        kill "$xp" 2>/dev/null
    else
        echo "  skip X11: no Xvfb"
    fi
fi

if [ $fail = 0 ]; then
    echo "== system-state: PASS =="
else
    echo "== system-state: FAILED =="
    exit 1
fi
