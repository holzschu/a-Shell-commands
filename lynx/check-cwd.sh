#!/bin/sh
# Use a host where the working directory is distinct from the guest root.
set -eu
unset CDPATH LYNX_CFG LYNX_STARTFILE
work=${1:?pass a fresh directory followed by the launcher and absolute module path}
shift
test "$#" -ge 2
mkdir "$work"
cd "$work"
printf '<html><body>Lynx directory check</body></html>\n' > local-marker.html
"$@" -dump > start.txt
grep -Fq 'local-marker.html' start.txt
"$@" -dump ./local-marker.html > explicit.txt
grep -Fq 'Lynx directory check' explicit.txt
echo 'PASS Lynx launch directory and explicit file'
