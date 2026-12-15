#!/bin/sh
# Run in the app with its bundled TERMINFO path and a fresh result directory:
# dash accept-zsh-startup.sh wasm /absolute/path/to/zsh.wasm
set -eu
if [ "$#" -lt 1 ] || [ -z "${TERMINFO:-}" ] || [ ! -d "$TERMINFO" ]; then
    echo 'Usage: set TERMINFO to the app database, then pass the Zsh invocation' >&2
    exit 2
fi
status=0
LC_ALL=C TERM=xterm-256color "$@" -f -i -c 'print -r -- interactive-started' \
    > startup.out 2> startup.err || status=$?
printf '%s\n' "$status" > startup.status
printf '%s\n' interactive-started > startup.expected
if [ "$status" -ne 0 ] || ! diff startup.expected startup.out > /dev/null; then
    echo 'FAIL interactive startup (see startup.{out,err,status})' >&2
    exit 1
fi
printf '%s\n' 'PASS interactive startup'
