#!/bin/sh
# Run in a directory containing valid.yaml and malformed.yaml.
set -eu

case ${1-} in
    valid|malformed) fixture=$1 ;;
    *) echo "Usage: $0 valid|malformed RUNNER [ARG ...]" >&2; exit 2 ;;
esac
shift
: "${1:?pass the reformatter or a runner followed by the Wasm path}"

echo "Running LibYAML $fixture"
status=0
"$@" < "$fixture.yaml" > "$fixture.stdout" 2> "$fixture.stderr" || status=$?
echo "LibYAML $fixture exit $status"

case $fixture in
    valid)
        test "$status" -eq 0
        test ! -s valid.stderr
        diff valid.yaml valid.stdout
        ;;
    malformed)
        test "$status" -eq 1
        grep -F 'Parser error: while parsing a flow sequence' malformed.stderr
        ;;
esac
echo "PASS LibYAML $fixture"
