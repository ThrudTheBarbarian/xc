#!/bin/sh
# run_network_flip.sh -- NetworkMonitor on Linux seeing connectivity come and go (network_flip.xc).
# The program runs in a network namespace of its own (unshare -rn), which has only the loopback; the script adds a dummy interface with an address and a default route, then takes them
# away, and the program must be told each time.  It needs a Linux machine that lets an unprivileged
# user make a network namespace: NETFLIP_HOST (an arm64 Linux host; default: UX_PI_HOST), reached
# over ssh, or skips.  Ubuntu's default AppArmor policy forbids it, which is why it is not the x86-64
# host.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
host=${NETFLIP_HOST:-${UX_PI_HOST:-}}
[ -n "$host" ] || { echo "== network-flip: skipped (set NETFLIP_HOST or UX_PI_HOST) =="; exit 0; }
ssh -o ConnectTimeout=8 -o BatchMode=yes "$host" 'unshare -rn true' >/dev/null 2>&1 || { echo "== network-flip: skipped (no network namespace on $host) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A arm64-linux -H "$here/../.." -o "$work/network_flip" "$here/network_flip.xc" -q
rdir=$(ssh "$host" 'mktemp -d')
scp -q "$work/network_flip" "$host:$rdir/"
# The loopback up first, as on any machine: FdWatch's poller wakes through a socket on 127.0.0.1,
# and a new namespace starts with the loopback down.  It is not a route, so the first path is
# still unsatisfied.
out=$(ssh "$host" "cd $rdir && unshare -rn sh -c '
  ip link set lo up
  ./network_flip > out.txt 2>&1 &
  p=\$!
  sleep 2
  ip link add d0 type dummy && ip addr add 192.0.2.2/24 dev d0 && ip link set d0 up && ip route add default dev d0
  sleep 2
  ip route del default dev d0; ip link del d0
  wait \$p
  cat out.txt'; rm -rf $rdir") || true
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== network-flip: FAILED =="; exit 1; }
echo "== network-flip: OK =="
