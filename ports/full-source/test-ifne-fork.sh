#!/bin/sh
# Run from a writable directory and pass absolute paths for the runner's files.
set -eu
export LC_ALL=C

if [ "$#" -lt 3 ]; then
    echo "Usage: $0 COREUTILS_IMAGE RUNNER [ARG ...] IFNE_IMAGE" >&2
    exit 2
fi
coreutils=$1
shift

start=$PWD
root="$start/.ifne-fork.$$"
mkdir "$root"
# a-Shell shares the host cwd with Dash. Leave the fixture before removing it.
trap 'cd "$start" && rm -f "$root/coreutils.wasm" "$root/input" "$root/actual" && rmdir "$root"' EXIT
cp "$coreutils" "$root/coreutils.wasm"
cd "$root"
chmod u+x ./coreutils.wasm

awk 'BEGIN { for (i = 1; i <= 4096; i++) printf "line %06d abcdefghijklmnopqrstuvwxyz\n", i }' > input
printf '\000last line' >> input

status=0
"$@" ./coreutils.wasm cat < input > actual || status=$?
printf 'ifne fork/exec exit %d, stdout %d/%d bytes\n' "$status" "$(wc -c < actual)" "$(wc -c < input)"
if [ "$status" -ne 0 ]; then
    exit "$status"
fi
diff -q input actual
echo 'PASS ifne fork/exec preserves the full binary stream and exits'
