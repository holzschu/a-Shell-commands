#!/bin/sh
# Run from a fresh receipts directory with the unmodified posixpat.tests and
# posixpat.right from the release archive. Run --check on the host after capture.
set -eu
export LC_ALL=C
unset BASH_ENV ENV
failed=0

check() {
  name=$1 expected_status=$2 expected_output=$3
  if ! test -f "$name.status" || ! test -f "$name.stderr" ||
     ! grep -Fxq "$expected_status" "$name.status" || [ -s "$name.stderr" ] ||
     ! printf '%s\n' "$expected_output" | cmp - "$name.stdout"; then
    printf '%s: failed (expected status %s, exact stdout and empty stderr)\n' "$name" "$expected_status" >&2
    failed=1
  fi
}

if [ "${1-}" = --check ]; then
  check subshell 0 'child:two
parent:one'
  check substitution 0 'substitution:one'
  check pipeline 0 'one:two:three'
  check background 0 'background:37'
  check interrupt 81 'trap:INT'
  check terminate 82 'trap:TERM'
  check exec 0 'exec:ok'
  case "$(cat invocation.status)" in
    1) ;; # Native control
    2) check installed 0 'installed:ok' ;;
    *) echo 'Missing or invalid invocation.status' >&2; exit 1 ;;
  esac
  check registered 0 'registered:ok'
  check registered_shlvl 0 '6'
  check missing_shlvl 37 'hook:000'
  check missing_high_shlvl 37 'hook:1001'
  test -f upstream.status && grep -Fxq 0 upstream.status && test -f upstream.stderr &&
    test ! -s upstream.stderr && cmp posixpat.right upstream.stdout || failed=1
  exit "$failed"
fi

case "$#" in
  1) exec_image=$(command -v "$1") ;;
  2) exec_image=$2 ;;
  *) exit 2 ;;
esac
printf '%s\n' "$#" > invocation.status
run() {
  name=$1
  shift
  status=0
  "$@" > "$name.stdout" 2> "$name.stderr" || status=$?
  printf '%s\n' "$status" > "$name.status"
}

run subshell "$@" -c 'v=one; (v=two; printf "child:%s\n" "$v"); printf "parent:%s\n" "$v"'
run substitution "$@" -c 'v=$(printf one); printf "substitution:%s\n" "$v"'
run pipeline "$@" -c 'set -o pipefail; printf "one\n" | { IFS= read -r v && printf "%s:two\n" "$v"; } | { IFS= read -r v && printf "%s:three\n" "$v"; }'
run background "$@" -c '(exit 37) & p=$!; [[ $p =~ ^[1-9][0-9]*$ && $p != $$ ]] || exit 1; wait "$p"; printf "background:%s\n" "$?"'
run exec "$@" -c 'exec "$1" -c "echo exec:ok"; printf "exec returned\n"; exit 1' _ "$exec_image"
if [ "$#" -eq 2 ]; then
  cp "$exec_image" probe.wasm3
  chmod +x probe.wasm3
  mkdir later
  : > later/probe
  chmod +x later/probe
  run installed "$@" -c 'PATH=$PWD:$PWD/later; probe -c "echo installed:ok"'
fi
run registered "$@" -c '
  [[ -n ${APPDIR-} ]] || exit 98
  PATH=$APPDIR/bin
  mkdir() { return 99; }
  if type -P mkdir; then exit 96; fi
  command mkdir registered-command.dir && [[ -d registered-command.dir ]] && printf "registered:ok\n"
'
# Keep the external command last so Bash can replace the shell without a fork.
run registered_shlvl "$@" -c '
  [[ -n ${APPDIR-} ]] || exit 98
  PATH=$APPDIR/bin; SHLVL=7
  if type -P printenv; then exit 96; fi
  command printenv SHLVL
'
run missing_shlvl "$@" -c '
  [[ -n ${APPDIR-} ]] || exit 98
  PATH=$APPDIR/bin; SHLVL=000
  command_not_found_handle() { printf "hook:%s\n" "$SHLVL"; return 37; }
  command ashell_missing_shlvl_probe
'
run missing_high_shlvl "$@" -c '
  [[ -n ${APPDIR-} ]] || exit 98
  PATH=$APPDIR/bin; SHLVL=1001
  command_not_found_handle() { printf "hook:%s\n" "$SHLVL"; return 37; }
  command ashell_missing_shlvl_probe
'
run upstream "$@" posixpat.tests
# The fork-only compound command installs its trap before publishing readiness.
# Do not exec a new shell with the asynchronous command's ignored SIGINT.
for row in interrupt terminate; do
  case "$row" in interrupt) signal=INT code=81 ;; terminate) signal=TERM code=82 ;; esac
  run "$row" "$@" -c 'ready=$3; [[ ! -e $ready ]] || exit 1; (trap "echo trap:$1; exit $2" "$1"; : > "$ready" || exit 1; while :; do :; done) & child=$!; until [[ -e $ready ]]; do if (( SECONDS >= 5 )); then kill -KILL "$child"; wait "$child"; exit 1; fi; done; kill -s "$1" "$child" || exit 1; wait "$child"' _ "$signal" "$code" "$row.ready"
done
