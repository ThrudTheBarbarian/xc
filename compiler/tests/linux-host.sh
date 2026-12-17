# linux-host.sh — sourced by the tests that build on one machine and run on
# an x86-64 Linux host: the host is $HOST (from XTC_LINUX_HOST or the test's
# own variable), reached over ssh, or, when the test itself runs on x86-64
# Linux and names no host (a gate's Linux leg, whose hosts have no ssh keys
# for each other), this machine.
#
#   . tests/linux-host.sh             (after HOST is set)
#   linux_host_ok                     true if there is a host to run on (here or over ssh)
#   on <command>                      run a shell command there
#   put <dir> <file>...               copy files into <dir> there
#   get <remote file> <local dir>     copy a file back from there
LINUX_LOCAL=0
[ -z "${HOST:-}" ] && [ "$(uname -sm)" = "Linux x86_64" ] && LINUX_LOCAL=1

linux_host_ok() {
    [ $LINUX_LOCAL = 1 ] && return 0
    [ -n "${HOST:-}" ] && ssh -o BatchMode=yes -o ConnectTimeout=6 "$HOST" true 2>/dev/null
}
on()  { if [ $LINUX_LOCAL = 1 ]; then bash -c "$1"; else ssh -o BatchMode=yes "$HOST" "$1"; fi; }
put() { local d=$1; shift; if [ $LINUX_LOCAL = 1 ]; then cp "$@" "$d/"; else scp -o BatchMode=yes -q "$@" "$HOST:$d/"; fi; }
get() { if [ $LINUX_LOCAL = 1 ]; then cp "$1" "$2/"; else scp -o BatchMode=yes -q "$HOST:$1" "$2/"; fi; }
