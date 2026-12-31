#!/bin/bash
# files-readdata.sh — Files.readData reads straight into the Data it returns
# (#2154). Its own buffer, copied into the Data, was never freed (a copy of
# every file read, a secret one too, left in memory) and was freed unwiped
# each time it grew. tests/driver/files-readdata/rd.xc reads a 1 MB file 200
# times (the peak resident size stays flat), a 2 MB file through a FIFO,
# which reports no size, into a secret Data (every marker read, none left in
# the memory the growing freed), and a directory (null).
#
#   bash tests/driver/files-readdata.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
perl -e 'print "XC-SECRET-2154-" . ("x" x 1009) for 1..1024' > "$W/big"       # 1 MB, 1024 markers
perl -e 'print "XC-SECRET-2154-" . ("y" x 1009) for 1..2048' > "$W/two"       # 2 MB, 2048 markers
mkfifo "$W/fifo"
mkdir "$W/dir"
perl -e 'alarm 600; exec @ARGV' "$XC" -q -O2 -H . -o "$W/rd" tests/driver/files-readdata/rd.xc > "$W/build" 2>&1 \
    || { echo "FAIL files-readdata: rd.xc does not build"; head -3 "$W/build"; exit 1; }
( cat "$W/two" > "$W/fifo" ) &
out=$(perl -e 'alarm 120; exec @ARGV' "$W/rd" "$W/big" "$W/fifo" "$W/dir" 2>&1)
wait
want='reads 200, peak flat
fifo markers 2048, left in freed memory 0
directory: null'
if [ "$out" = "$want" ]; then echo "files-readdata: ok"; exit 0; fi
echo "FAIL files-readdata:"; diff <(echo "$want") <(echo "$out")
exit 1
