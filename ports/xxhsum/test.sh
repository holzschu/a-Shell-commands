#!/bin/sh
# Run against a native executable or a guest launcher with fixed arguments.
set -eu
export LC_ALL=C
: "${1:?pass the command path or runner followed by the guest path}"
start=$PWD
root="$start/.xxhsum-test.$$"
mkdir "$root"
# a-Shell shares the host cwd with Dash. Leave the fixture before removing it.
trap 'cd "$start" && rm -rf "${root:?}"' EXIT
cd "$root"

printf abc > sample
printf '44bc2cf5ad770999  sample\n' > manifest
"$@" -H64 sample > actual
diff manifest actual
echo 'PASS XXH64 file checksum 44bc2cf5ad770999'

printf 'XXH3_78af5f94892f3950  stdin\n' > expected
"$@" -H3 < sample > actual
diff expected actual
echo 'PASS XXH3 stdin checksum 78af5f94892f3950'

"$@" -c manifest > actual
printf 'sample: OK\n' > expected
diff expected actual
echo 'PASS manifest verification accepts matching bytes'

printf abd > sample
status=0
"$@" -c manifest > actual 2> error || status=$?
test "$status" -eq 1
printf 'sample: FAILED\n1 computed checksum did NOT match\n' > expected
diff expected actual
echo 'PASS manifest verification rejects modified bytes with exit 1'
