# tools/mac_run.sh -- sourced by the macOS gates that open windows (AppKit, GTK, Rocks).
#
#   ux_mac_run [-t seconds] [NAME=value ...] <binary> [args]
#
# runs a test program here, or, when UX_MAC_GUI_HOST names another Mac (build.env), on that Mac,
# so its windows open on that Mac's screen and not on this one.  UX_MAC_GUI_HOST=local runs it here
# for once (an empty value would not override build.env).
#
# On another Mac the run waits until that Mac's 1-minute load average is under UX_MAC_MAX_LOAD (10), as
# the hosts' rule is, checking every 30 s for up to UX_MAC_LOAD_WAIT seconds (3600), then fails;
# UX_MAC_LOAD_FORCE=1 skips the wait.  Its messages go to stderr: callers capture the program's output.
#
# -t ends the run after that many seconds, on whichever Mac it runs.  NAME=value pairs are set for
# the program (values without spaces).  On another Mac the binary's directory is copied there and
# the files the program writes in it come back (a test may leave files for the script to read); the
# NAME=value pairs and the exported UX_* variables go with it, with that directory's path rewritten.
# The binary finds its shim (libUXAppKit/libUXGtk) by DYLD_LIBRARY_PATH; a GTK test needs Homebrew's
# gtk4 there at this Mac's version or a later one.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"

ux_mac_run() {
    _secs=
    _vars=
    if [ "$1" = -t ]; then
        _secs=$2
        shift 2
    fi
    while :; do
        case "$1" in
            [A-Za-z_]*=*) _vars="$_vars $1"; shift ;;
            *) break ;;
        esac
    done
    _bin=$1
    shift
    if [ -z "${UX_MAC_GUI_HOST:-}" ] || [ "$UX_MAC_GUI_HOST" = local ]; then
        if [ -n "$_secs" ]; then
            env $_vars timeout "$_secs" "$_bin" "$@"
        else
            env $_vars "$_bin" "$@"
        fi
        return
    fi
    if [ "${UX_MAC_LOAD_FORCE:-0}" != 1 ]; then
        _max=${UX_MAC_MAX_LOAD:-10}
        _left=${UX_MAC_LOAD_WAIT:-3600}
        _said=0
        while :; do
            _load=$(ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" 'sysctl -n vm.loadavg' 2>/dev/null | awk '{print int($2)}')
            [ -n "$_load" ] && [ "$_load" -lt "$_max" ] && break
            if [ "$_left" -le 0 ]; then
                echo "FAIL: $UX_MAC_GUI_HOST stayed at load ${_load:-?} (limit $_max)" >&2
                return 1
            fi
            if [ "$_said" = 0 ]; then
                echo "ux_mac_run: $UX_MAC_GUI_HOST at load ${_load:-?}; waiting for it to drop under $_max" >&2
                _said=1
            fi
            sleep 30
            _left=$((_left - 30))
        done
    fi
    _dir=$(dirname "$_bin")
    _rdir=$(ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" 'mktemp -d') || { echo "FAIL: $UX_MAC_GUI_HOST unreachable"; return 1; }
    scp -qr "$_dir/." "$UX_MAC_GUI_HOST:$_rdir/"
    # From xcc 0.9.2 a program loads @rpath/libRuntime.dylib, found beside it or in the xcc that built
    # it; the other Mac may not have that xcc, so the runtime goes with the program, as a user ships it.
    if [ ! -f "$_dir/libRuntime.dylib" ]; then
        _rt=$(otool -l "$_bin" 2>/dev/null | awk '/LC_RPATH/ { r = 1 } r && $1 == "path" { print $2; r = 0 }' |
            while read -r _p; do [ -f "$_p/libRuntime.dylib" ] && { echo "$_p/libRuntime.dylib"; break; }; done) || true
        # (`|| true` and an if, not `[ ] && scp`: a program that needs no runtime library beside it must
        # not leave a false status for a gate's set -e to end the shell on)
        if [ -n "$_rt" ]; then
            scp -q "$_rt" "$UX_MAC_GUI_HOST:$_rdir/"
        fi
    fi
    _envs=$( (env | grep '^UX_' | grep -v '^UX_MAC_GUI_HOST=' || true; for _v in $_vars; do echo "$_v"; done) |
        sed -e "s|$_dir|$_rdir|g" -e "s/'/'\\\\''/g" -e "s/^\([^=]*\)=\(.*\)$/\1='\2'/" | tr '\n' ' ')
    _run="env $_envs DYLD_LIBRARY_PATH=$_rdir ./$(basename "$_bin") $*"
    if [ -n "$_secs" ]; then
        # no timeout(1) on a stock Mac: a watchdog ends the program, and its status is the program's
        _run="$_run & p=\$!; (sleep $_secs; kill \$p 2>/dev/null) & w=\$!; wait \$p; r=\$?; kill \$w 2>/dev/null; exit \$r"
    fi
    _rc=0
    # The GUI Mac's display awake for the run (and woken if it slept): with it asleep the display link
    # stops (appkit-pacing) and clicks do not route (appkit-scrollclick).  caffeinate -w holds the
    # assertion for as long as the run's shell lives, and changes nothing in the Mac's own settings.
    ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" "cd $_rdir && touch .ux_mac_run && { caffeinate -du -w \$\$ >/dev/null 2>&1 & } && sleep 1 && $_run" || _rc=$?
    # only what the program wrote: the rest is already here, and may have changed here since
    ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" "cd $_rdir && find . -type f -newer .ux_mac_run | tar cf - -T -" 2>/dev/null |
        (cd "$_dir" && tar xf - 2>/dev/null) || true
    ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" "rm -rf $_rdir" || true
    return $_rc
}
