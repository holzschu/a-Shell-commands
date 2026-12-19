#!/bin/sh
# Run against a native executable or a guest launcher with fixed arguments.
set -eu
export LC_ALL=C
: "${1:?pass the command path or runner followed by the guest path}"
start=$PWD
root="$start/.ifne-test.$$"
mkdir "$root"
# a-Shell shares the host cwd with Dash. Leave the fixture before removing it.
trap 'cd "$start" && rm -rf "${root:?}"' EXIT
cd "$root"

awk 'BEGIN { for (i = 1; i <= 4096; i++) printf "line %06d abcdefghijklmnopqrstuvwxyz\n", i }' > input
printf '\000last line\n' >> input
missing=ifne-test-nonexistent-command

"$@" "$missing" < /dev/null > actual
test ! -s actual
echo 'PASS empty input skips child'

"$@" -n "$missing" < input > actual
diff input actual
echo 'PASS inverse mode passes nonempty input through byte for byte'

"$@" cat < input > actual
diff input actual
echo 'PASS child receives the full input stream'

printf 'log files found\n' > expected
status=0
"$@" echo log files found < input > actual 2> error || status=$?
diff expected actual
if [ "$status" -ne 0 ] || [ -s error ]; then
    cat error >&2
    echo "FAIL child ignores stdin (status $status)" >&2
    exit 1
fi
echo 'PASS child can ignore a full input stream'

status=0
"$@" "${IFNE_TEST_SHELL:-sh}" -c 'exit 23' < input 2> error || status=$?
test "$status" -eq 23
test ! -s error
echo 'PASS child that ignores stdin retains exit status 23'

export IFNE_TEST_VALUE='inherited value'
printf 'inherited value\ntwo words\nfixture\n' > expected
printf 'fixture\n' > marker
# The child shell expands its own environment and positional argument.
# shellcheck disable=SC2016
"$@" -n "${IFNE_TEST_SHELL:-sh}" -c 'printf "%s\n" "$IFNE_TEST_VALUE" "$1"; cat marker' sh 'two words' < /dev/null > actual
diff expected actual
echo 'PASS child inherits cwd and environment and receives arguments'

status=0
"$@" -n "${IFNE_TEST_SHELL:-sh}" -c 'exit 23' < /dev/null || status=$?
test "$status" -eq 23
echo 'PASS child exit status 23'

status=0
"$@" -n "$missing" < /dev/null 2> error || status=$?
test "$status" -eq 1
grep -Fq "$missing" error
echo 'PASS missing child exits 1 with a diagnostic'
