#!/bin/sh
# Run in a fresh result directory: dash accept-zsh.sh wasm /path/to/zsh.wasm
# Repeat with wasmkit. A host zsh executable is useful only as a fixture control.
# The embedded programs are expanded by the Zsh under test, not the driver.
# shellcheck disable=SC2016
set -eu
if [ "$#" -lt 1 ]; then
    echo 'Usage: dash accept-zsh.sh INVOCATION [ARG ...]' >&2
    exit 2
fi

run() {
    actual_status=0
    "$@" > "$label.out" 2> "$label.err" || actual_status=$?
    printf '%s\n' "$actual_status" > "$label.status"
}

label=version
run "$@" --version
if [ "$actual_status" -ne 0 ] || ! grep -q '^zsh 5\.9\.2 ' "$label.out" || [ -s "$label.err" ]; then
    echo 'FAIL version (see version.{out,err,status})' >&2
    exit 1
fi

check() {
    label=$1
    expected_status=$2
    expected_stdout=$3
    program=$4
    shift 4
    run "$@" -f -c "$program"
    printf '%s\n' "$expected_stdout" > "$label.expected"
    if [ "$actual_status" -ne "$expected_status" ] || ! diff "$label.expected" "$label.out" > /dev/null || [ -s "$label.err" ]; then
        printf 'FAIL %s (expected status %s, got %s)\n' "$label" "$expected_status" "$actual_status" >&2
        return 1
    fi
    printf 'PASS %s\n' "$label"
}

failed=0
check subshell 0 'child
parent' 'v=parent; (v=child; print -r -- "$v"); print -r -- "$v"' "$@" || failed=1
check cmdsubst 0 'value:7' 'v=$(print -r -- value; exit 7); s=$?; print -r -- "$v:$s"' "$@" || failed=1
check pipeline 0 'value:7:0' '{ print -r -- value; return 7 } | read -r v; s=($pipestatus); print -r -- "$v:$s[1]:$s[2]"' "$@" || failed=1
check procsubst 0 'value' 'read -r v < <(print -r -- value); print -r -- "$v"' "$@" || failed=1
check background 0 'wait:19' '(exit 19) & p=$!; [[ $p == <1-> ]] || exit 1; wait "$p"; s=$?; print -r -- "wait:$s"' "$@" || failed=1
check trap 0 'handled
resumed' 'trap '\''print -r -- handled'\'' USR1; kill -USR1 $$; print -r -- resumed' "$@" || failed=1
# The a-Shell sh command dispatches native commands. Dash supplies shell builtins.
check exec 23 'replaced' 'exec dash -c '\''printf "replaced\n"; exit 23'\''; print -r -- unreachable' "$@" || failed=1
if [ "$#" -eq 2 ] && { [ "${1##*/}" = wasm ] || [ "${1##*/}" = wasmkit ]; }; then
    printf '%s\n' '#!/bin/sh' 'echo "wrapper:$1"' > wrapper
    chmod +x wrapper
    check wrapper 0 'wrapper:ok' './wrapper ok' "$@" || failed=1
    cp "$2" probe.wasm3
    chmod +x probe.wasm3
    mkdir later
    : > later/probe
    chmod +x later/probe
    check installed 0 'installed:ok' 'PATH=$PWD:$PWD/later; probe -f -c "print -r -- installed:ok"' "$@" || failed=1
fi
printf '%s\n' "$failed" > result
exit "$failed"
