# tools/ios_sim.sh -- boot the iPhone simulator for a test and shut it down afterwards, but only when
# this script was the one that booted it: a simulator the user (or another job) already had running
# stays up.  Source it, call ux_sim_boot <udid> where the script used to boot, and call
# ux_sim_cleanup from the script's EXIT trap.  A simulator left booted holds ~240 processes and
# ~15 GB of memory.
UX_SIM_BOOTED=
ux_sim_boot() {
    if ! xcrun simctl list devices 2>/dev/null | grep -F "$1" | grep -q "(Booted)"; then
        xcrun simctl boot "$1" >/dev/null 2>&1 && UX_SIM_BOOTED=$1
    fi
    xcrun simctl bootstatus "$1" >/dev/null 2>&1 || true
}
ux_sim_cleanup() {
    if [ -n "$UX_SIM_BOOTED" ]; then
        xcrun simctl shutdown "$UX_SIM_BOOTED" >/dev/null 2>&1 || true
        UX_SIM_BOOTED=
    fi
}
