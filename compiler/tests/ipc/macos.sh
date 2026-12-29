#!/bin/bash
# macos.sh — IPC between two processes on macOS: a worker installed as a
# per-user launchd job, started by launchd on demand and reached over XPC,
# and a client calling it (private:docs/Design/ipc.md §11, phase 4).
#
#   M1  calls: blocking, one-way, asynchronous; the worker's own error; the
#       default requirement (this client is signed ad hoc, so it is the
#       worker's code directory hash that IPC.install recorded)
#   M2  an explicit cdhash requirement: the worker's, then a wrong one
#   M3  a newer client than the worker: unsupportedMethod, signatureMismatch
#   M4  a different major version: versionMismatch
#   M5  the worker crashes in a call: interrupted; launchd starts it again
#   M6  a malformed message: decodeFailed, and the worker carries on
#   M7  the worker's executable swapped for other code: authenticationFailed
#   M8  a name nothing serves
#   M9  SharedBuffer: 64 MB to the worker, read-only there and empty in the
#       sender; a sender that kept a writable alias of the region and writes
#       through it after the send does not change the worker's bytes; a
#       buffer in a reply
#   M10 events: the worker's onClientGone after a client exits; a client's
#       onInterrupted when the worker crashes, after the failed call
#   M11 IPC.status: notInstalled before the install and after the uninstall,
#       installed until the first call starts the worker, then running;
#       needsApproval while launchd has the job disabled (a second name,
#       always the same one, so launchd's list of disabled jobs keeps a
#       single entry from this test)
#   M12 limits over XPC: a call larger than the worker's limit fails with
#       tooLarge and the worker carries on; one larger than the client's own
#       limit is not sent
#   M13 IPC.exitWhenIdle: the worker stays while a client is connected,
#       exits once none is, and the next client starts it again
#   M14 IPC.currentPeer over XPC: the worker sees the calling process and user
#   M15 publisher(keyId): a worker in a bundle signed with the key, one
#       signed with a key the first handed over to, and one signed with
#       another key; a worker taking only clients signed with the
#       key: a client in such a bundle, one outside any bundle, (a) one whose
#       file is replaced by other signed code after it started, and (b) one
#       that execs into a program outside the bundle after a call
#   M17 secret SharedBuffer over XPC: the worker's copy is in secret storage
#       and read-only; the reply's is too, and a copy of it is secret and
#       writable; a plain SharedBuffer stays plain
#   M16 SMAppService, from an app built with --emit-app --app-service
#       and --app-daemon: a per-user service registers, runs on the first
#       call and unregisters; a system service registers as needsApproval
#       and unregisters; a system service from outside an app is refused
#       with the reason (fixed names, so the system's list of background
#       items keeps one entry each from this test)
#
# Needs an arm64 macOS login session (launchctl's gui domain). XC is the
# compiler (default bin/osx/xcc), run from compiler/.
set -u
cd "$(dirname "$0")/../.." || exit 1
XC=${XC:-bin/osx/xcc}
case "$(uname -s)" in Darwin) ;; *) echo "== ipc-macos: skipped (macOS only) =="; exit 0 ;; esac
launchctl print "gui/$(id -u)" >/dev/null 2>&1 || { echo "== ipc-macos: skipped (no gui session for launchctl) =="; exit 0; }

# One run at a time for this user: the approval and app service names are
# fixed, so two runs at once would register the same launchd labels. The
# lock is a flock on fd 9, which the kernel drops when this shell exits,
# however it ends.
lock="/tmp/xc-ipc-macos.$(id -u).lock"
exec 9>>"$lock" || { echo "== ipc-macos: FAILED: cannot open $lock =="; exit 1; }
# exit 0: locked; 1: another run holds it; 2: no lock could be taken at all
lockfd() {
    perl -e 'use Fcntl ":flock"; open(my $f, ">&=", 9) or exit 2; alarm $ARGV[0] if $ARGV[0];
             exit 0 if flock($f, $ARGV[0] ? LOCK_EX : LOCK_EX|LOCK_NB);
             exit(($!{EWOULDBLOCK} || $!{EINTR}) ? 1 : 2)' "$1"
}
lockfd 0; rc=$?
if [ $rc = 1 ]; then
    echo "ipc-macos: waiting for another run to finish"
    lockfd 1800; rc=$?
    [ $rc = 1 ] || [ $rc = 142 ] && { echo "== ipc-macos: FAILED: another run held $lock for 30 minutes =="; exit 1; }
fi
[ $rc = 0 ] || { echo "== ipc-macos: FAILED: cannot lock $lock (perl's flock, status $rc) =="; exit 1; }

# What an earlier run that was killed left behind: its launchd jobs and
# their plists. Nothing else uses these names, and no other run is active.
uid=$(id -u)
launchctl list 2>/dev/null | awk '{print $3}' | grep '^org\.compile-xc\.test\.ipc' | while read -r l; do
    launchctl bootout "gui/$uid/$l" >/dev/null 2>&1
done
for f in "$HOME"/Library/LaunchAgents/org.compile-xc.test.ipc*.plist; do
    [ -f "$f" ] && rm -f "$f"
done

work=$(mktemp -d /tmp/xc-ipc.XXXXXX)
name="org.compile-xc.test.ipc$$-$RANDOM"
appr="org.compile-xc.test.ipc-approval"
sm="org.compile-xc.test.ipc-app"
cleanup() {
    [ -x "$work/client" ] && "$work/client" uninstall "$name" >/dev/null 2>&1
    launchctl enable "gui/$(id -u)/$appr" >/dev/null 2>&1
    [ -x "$work/client" ] && "$work/client" uninstall "$appr" >/dev/null 2>&1
    if [ -x "$work/T.app/Contents/MacOS/T" ]; then
        "$work/T.app/Contents/MacOS/T" uninstall "$sm" >/dev/null 2>&1
        "$work/T.app/Contents/MacOS/T" uninstall "${sm}d" >/dev/null 2>&1
    fi
    launchctl bootout "gui/$uid/$name" >/dev/null 2>&1
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

fail=0
for p in worker client; do
    "$XC" -q -o "$work/$p" "tests/ipc/$p.xc" || { echo "== ipc-macos: $p does not build =="; exit 1; }
done
"$XC" -q -D SEAL_PLAIN -o "$work/client.ns" tests/ipc/client.xc || { echo "== ipc-macos: client.ns does not build =="; exit 1; }
# other code at the worker's path, for M7
"$XC" -q -D SWAPPED -o "$work/worker.swapped" tests/ipc/worker.xc || exit 1

run() {     # run <timeout seconds> <client args...>
    local t=$1; shift
    perl -e 'alarm shift; exec @ARGV' "$t" "$work/client" "$@" 2>&1
}
expect() {  # expect <case> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "$1 ok"; else
        # the first line that differs, on the FAILED line itself, so a log
        # that keeps only that line still says why
        local e g n=1
        while :; do
            e=$(printf '%s\n' "$2" | sed -n "${n}p"); g=$(printf '%s\n' "$3" | sed -n "${n}p")
            [ "$e" != "$g" ] && break
            [ -z "$e$g" ] && break
            n=$((n+1))
        done
        echo "$1 FAILED: line $n: expected \"$e\", got \"${g:-(nothing)}\""
        echo "  expected:"; printf '%s\n' "$2" | sed 's/^/    /'
        echo "  got:"; printf '%s\n' "$3" | sed 's/^/    /'; fail=1; fi
}
hash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }

expect M11 "status notInstalled" "$(run 30 status "$name")"
expect install "installed" "$(run 30 install "$name" "$work/worker")"
expect M11 "status installed" "$(run 30 status "$name")"

expect M1 "add 42 (none)
echo hello! (none)
echo error: nothing to echo
notes 2
async add 42 (none)
peer 1.4" "$(run 60 calls "$name")"
expect M11 "status running" "$(run 30 status "$name")"
expect M12 "limits: worker's tooLarge: IPC: the call is 2000135 bytes, more than the limit of 1048576
limits: client's: IPC: the call is 2000135 bytes, more than the limit of 1000000
limits: then add 3 (none)" "$(run 60 limits "$name")"

expect M2 "cdhash: add 3 (none)" "$(run 30 cdhash "$name" "$(hash "$work/worker")")"
expect M2 "cdhash: add 0 (IPC: the worker does not meet the requirement)" \
       "$(run 30 cdhash "$name" 0123456789abcdef0123456789abcdef01234567)"

expect M4 "major: IPC: the worker has Calc 1.4; this program uses Calc 2.x" "$(run 30 major "$name")"

expect M5 "crash: IPC: the worker exited or crashed during the call
after: add 7 (none), new process yes" "$(run 60 crash "$name")"

expect M6 "raw: IPC: not an IPC message
raw: then add 17 (none)" "$(run 30 raw "$name")"

expect M9 "shm: sum right, 67108864 bytes, read-only in the worker: yes (none); sender's now 0 bytes
shm: alias made; kept 1048576 bytes; after the sender wrote through it the worker sees 1 and 1
shm: reply buffer 300000 bytes, ends 5 5, read-only yes (none)" "$(run 60 shm "$name")"
expect M17 "seal: worker's argument secret 1, read-only 1; reply secret 1, read-only 1 (none)
seal: reply 4 bytes, plaintext ABC!
seal: sender's now 0 bytes, bytes null
seal: copy secret 1, writable 1
seal: plain parameter stays plain: worker secret 0, sender's now 0 bytes, bytes null (none)
sealsig: IPC: 'seal' has a different signature in the worker" "$(run 60 seal "$name"; perl -e 'alarm shift; exec @ARGV' 30 "$work/client.ns" sealsig "$name" 2>&1)"

run 30 calls "$name" >/dev/null
expect M10 "gone: the worker saw a client go: yes (none)" "$(run 30 gonecount "$name")"
expect M10 "events: crash call: IPC: the worker exited or crashed during the call
events: interrupted
events: then add 5 (none)" "$(run 60 events "$name")"

# M3: the worker as an older 1.1
expect install "installed" "$(run 30 install "$name" "$work/worker" old)"
expect M3 "older: IPC: the worker's Calc is 1.1 and has no 'notes'
older: IPC: 'echo' has a different signature in the worker
older: add 11; peer 1.1" "$(run 30 older "$name")"
expect install "installed" "$(run 30 install "$name" "$work/worker")"

expect M14 "caller: the worker sees this process: yes, this user: yes (none)" "$(run 30 caller "$name")"

# M13: the worker exits when idle
expect install "installed" "$(run 30 install "$name" "$work/worker" idle)"
expect M13 "idle: kept while a client is connected: yes (none)
idle: after the client left: installed
idle: started again: yes (none)" "$(run 90 idle "$name")"
expect install "installed" "$(run 30 install "$name" "$work/worker")"

# M15: publisher(keyId)
bx=Exec/macos-arm64
k1=$(run 30 bundle "$work/wb" "$work/worker" wk "$work/key1"); chmod +x "$work/wb/$bx/wk"
k2=$(run 30 bundle "$work/wb2" "$work/worker" wk "$work/key2")
expect install "installed" "$(run 30 install "$name" "$work/wb/$bx/wk")"
expect M15 "pubworker: add 9 (none)" "$(run 30 pubworker "$name" "$k1")"
expect M15 "pubworker: add 0 (IPC: the worker is not the publisher's: $work/wb is signed with another publisher's key)" \
       "$(run 30 pubworker "$name" "$k2")"
run 30 bundle "$work/wb3" "$work/worker" wk "$work/key3" "$work/key1" >/dev/null; chmod +x "$work/wb3/$bx/wk"
expect install "installed" "$(run 30 install "$name" "$work/wb3/$bx/wk")"
expect M15 "pubworker: add 9 (none)" "$(run 30 pubworker "$name" "$k1")"
expect install "installed" "$(run 30 install "$name" "$work/worker" pub "$k1")"
run 30 bundle "$work/cb" "$work/client" cl "$work/key1" >/dev/null; chmod +x "$work/cb/$bx/cl"
in_bundle() { perl -e 'alarm shift; exec @ARGV' "$1" "$work/cb/$bx/cl" "${@:2}" 2>&1; }
expect M15 "later: add 2 (none)" "$(in_bundle 30 later "$name" 0)"
expect M15 "later: add 0 (IPC: the worker refused this program: it does not meet the worker's requirement)" "$(run 30 later "$name" 0)"
# (a): the client starts, says so, and waits; its file is replaced; then it connects
mkdir -p "$work/sync"
in_bundle 90 later "$name" "$work/sync" > "$work/a.out" &
t=0; while [ ! -f "$work/sync/ready" ] && [ $t -lt 300 ]; do sleep 0.1; t=$((t+1)); done
[ -f "$work/sync/ready" ] || echo "M15a note: the client did not start within 30 s"
run 30 bundle "$work/cb2" "$work/worker" cl "$work/key1" >/dev/null; chmod +x "$work/cb2/$bx/cl"
rm -rf "$work/cb"; mv "$work/cb2" "$work/cb"
touch "$work/sync/go"
wait
expect M15a "later: add 0 (IPC: the worker refused this program: it does not meet the worker's requirement)" "$(cat "$work/a.out")"
rm -rf "$work/cb"; run 30 bundle "$work/cb" "$work/client" cl "$work/key1" >/dev/null; chmod +x "$work/cb/$bx/cl"
expect M15b "execs: before, add 4 (none)
later: add 0 (IPC: the worker refused this program: it does not meet the worker's requirement)" "$(in_bundle 30 execs "$name" "$work/client")"
expect install "installed" "$(run 30 install "$name" "$work/worker")"

# M7: other code where the installed worker was; the recorded hash refuses it
launchctl kill SIGKILL "gui/$(id -u)/$name" >/dev/null 2>&1
mv "$work/worker.swapped" "$work/worker"     # a new file, as an update would write
expect M7 "add 0 (IPC: the worker does not meet the requirement)" "$(run 60 calls "$name" | head -1)"

expect uninstall "uninstalled" "$(run 30 uninstall "$name")"
expect M11 "status notInstalled" "$(run 30 status "$name")"
expect install "installed" "$(run 30 install "$appr" "$work/worker")"
launchctl disable "gui/$(id -u)/$appr"
expect M11 "status needsApproval" "$(run 30 status "$appr")"
launchctl enable "gui/$(id -u)/$appr"
expect M11 "status installed" "$(run 30 status "$appr")"
expect uninstall "uninstalled" "$(run 30 uninstall "$appr")"
expect M8 "none: IPC: nothing serves '$name'
none: IPC: nothing serves '$name'" "$(run 30 none "$name")"

# M16: SMAppService (macOS 13 and later)
if [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ]; then
    app="$work/T.app"
    "$XC" -q --emit-app --bundle-id org.compile-xc.test.ipcapp \
        --app-service "$sm=$work/worker" --app-daemon "${sm}d=$work/worker" \
        -o "$app" tests/ipc/client.xc || { echo "== ipc-macos: T.app does not build =="; exit 1; }
    ac=$app/Contents/MacOS/T
    inapp() { perl -e 'alarm shift; exec @ARGV' "$1" "$ac" "${@:2}" 2>&1; }
    expect M16 "status notInstalled
installed" "$(inapp 30 status "$sm"; inapp 30 install "$sm" /unused)"
    # The system may hold a per-user service for the user's approval (it
    # does after the same item has been registered often); then the call
    # cannot be made, and the run says so.
    st=$(inapp 30 status "$sm")
    if [ "$st" = "status needsApproval" ]; then
        echo "M16 note: the system holds the per-user service for approval; its call is not checked this run"
    else
        expect M16 "status installed" "$st"
        expect M16 "add 42 (none)
status running" "$(inapp 60 calls "$sm" | head -1; inapp 30 status "$sm")"
    fi
    expect M16 "uninstalled
status notInstalled" "$(inapp 30 uninstall "$sm"; inapp 30 status "$sm")"
    expect M16 "installed
status needsApproval
uninstalled
status notInstalled" "$(inapp 30 sysinstall "${sm}d" /unused; inapp 30 status "${sm}d"; inapp 30 uninstall "${sm}d"; inapp 30 status "${sm}d")"
    expect M16 "install: IPC.install: a system service is installed from an app built with --app-daemon ${sm}d=<worker>, on macOS 13 or later" \
           "$(run 30 sysinstall "${sm}d" /unused)"
fi

[ $fail = 0 ] && echo "== ipc-macos: OK ==" || { echo "== ipc-macos: FAILED =="; exit 1; }
