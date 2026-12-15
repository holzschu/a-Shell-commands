#!/bin/bash
# Run against a signed Mini with an idle, focused Simulator terminal.
set -euo pipefail
if [[ $# != 5 ]]; then
    printf 'usage: bash %s SIMULATOR BUNDLE wasm|wasmkit CATALOG RECEIPTS\n' "$0" >&2
    exit 2
fi
sim=$1 bundle=$2 engine=$3 catalog=$4 receipts=$5
case $engine in wasm|wasmkit) ;; *) exit 2 ;; esac
completion_key=${ZSH_COMPLETION_KEY:-tab}
case $completion_key in tab|ctrl-i) ;; *) exit 2 ;; esac
here=$(cd "${0%/*}" && pwd -P)
data=$(xcrun simctl get_app_container "$sim" "$bundle" data)
dir=$(mktemp -d "$data/Documents/zsh-completion.XXXXXXXX")
mkdir "$receipts"
archive() {
    local rc=$?
    for file in "$dir/"*.{out,err,status,sha256}; do
        if [[ -f $file ]]; then cp "$file" "$receipts/"; fi
    done
    exit "$rc"
}
trap archive EXIT
cp -R "$catalog" "$dir/catalog"
digest=$(jq -er '.sha256 | select(test("^[a-f0-9]{64}$"))' "$catalog/receipts/zsh.json")
cp "$here/accept-zsh-functions.zsh" "$dir/functions.zsh"
printf '%s\n' path-probe > "$dir/path-probe-marker"
# shellcheck disable=SC2016
printf '%s\n' 'unset HISTFILE' 'PS1="completion %# "' \
    'source ./functions.zsh > functions.out' \
    'completion_command_probe() { print -r -- command-completed > command.out; }' \
    'bindkey "^I" > tab-binding.out' \
    'print -r -- "$options[zle]" > ready.out' > "$dir/.zshrc"
# shellcheck disable=SC2016
printf '%s\n' 'cd "${0%/*}" || exit 125' \
    "export ASHELL_ZSH_ENGINE=$engine" \
    "expected=$digest" \
    'run() {' \
    '  export HOME="$PWD/test-home" PKG_SERVER="file://$PWD/catalog"' \
    '  mkdir -p "$HOME/tmp" || return 125' \
    '  dash "$APPDIR/bin/pkg" install zsh > pkg.out 2> pkg.err || return 125' \
    '  test -x "$HOME/Documents/bin/zsh" && test ! -s pkg.err || return 125' \
    '  sha256 "$HOME/Documents/bin/zsh.wasm3" > guest.sha256 || return 126' \
    '  read -r actual < guest.sha256' \
    '  test "${actual##* }" = "$expected" || return 126' \
    '  if [ "$ASHELL_ZSH_ENGINE" = wasm ]; then' \
    '    for attempt in 1 2 3 4 5; do' \
    '      wasm "$HOME/Documents/bin/zsh.wasm3" --version > warmup.out 2> warmup.err &&' \
    '        grep -q "^zsh 5\.9\.2 " warmup.out && break' \
    '      sleep 1' \
    '    done' \
    '    grep -q "^zsh 5\.9\.2 " warmup.out || return 126' \
    '  fi' \
    '  export ZDOTDIR="$PWD" TERM=xterm-256color' \
    '  "$HOME/Documents/bin/zsh" -di 2> shell.err' \
    '}' 'run' 'printf "%s\n" "$?" > shell.status' > "$dir/run.sh"
wait_file() {
    # shellcheck disable=SC2016
    gtimeout "$2" bash -c 'until [ -s "$1" ]; do sleep .1; done' _ "$dir/$1"
}
key() { axe key "$1" --udid "$sim"; }
type_text() { axe type "$1" --layout us --udid "$sim"; }
# Complete a unique script path at the app's own prompt, before starting Zsh.
# shellcheck disable=SC2016
printf '%s\n' 'printf "app-prompt-completed\n" > "${0%/*}/app-prompt.out"' > "$dir/prompt-completion-marker.sh"
type_text "dash ~/Documents/${dir##*/}/prompt-completion-m"
sleep 1
key 43
sleep 1
key 40
wait_file app-prompt.out 12
grep -qx app-prompt-completed "$dir/app-prompt.out"
type_text "dash ~/Documents/${dir##*/}/run.sh"
key 40
# Report initialization failures without hiding them behind a readiness timeout.
# shellcheck disable=SC2016
gtimeout 60 bash -c 'until [ -s "$1/ready.out" ] || [ -s "$1/shell.status" ]; do sleep .1; done' _ "$dir"
if [[ ! -s $dir/ready.out ]]; then
    for file in "$dir/"{pkg,warmup,shell}.err; do
        if [[ -s $file ]]; then cat "$file" >&2; fi
    done
    status=$(<"$dir/shell.status")
    if [[ $status -lt 1 || $status -gt 255 ]]; then exit 1; fi
    exit "$status"
fi
grep -qx zsh-functions-ok "$dir/functions.out"
grep -qx on "$dir/ready.out"
complete_line() {
    type_text "$1"
    sleep 1
    if [[ $completion_key == tab ]]; then
        key 43
    else
        axe key-combo --modifiers 224 --key 12 --udid "$sim"
    fi
    sleep 1
    key 40
}
complete_line 'completion_command_pr'
wait_file command.out 12
grep -qx command-completed "$dir/command.out"
complete_line 'print -r > path.out -- ./path-probe-m'
wait_file path.out 12
grep -qx './path-probe-marker' "$dir/path.out"
# Stock ZLE has passed above. Now record the raw binding input in ZLE itself.
# shellcheck disable=SC2016
printf '%s\n' 'record_tab_byte() { print -rn -- "$KEYS" >> tab-bytes.out; }' \
    'zle -N record_tab_byte' 'bindkey "^I" record_tab_byte' \
    'print -r -- ready > tab-byte-ready.out' > "$dir/tab-witness.zsh"
type_text 'source ./tab-witness.zsh'
key 40
wait_file tab-byte-ready.out 12
key 43
wait_file tab-bytes.out 12
sleep .4
test "$(od -An -tu1 "$dir/tab-bytes.out" | xargs)" = '9'
if ! axe describe-ui --minimal-keys --udid "$sim" | jq -e 'any(..|objects; .type=="Button" and .AXLabel=="Tab")' >/dev/null; then
    axe key-combo --modifiers 226,227 --key 23 --udid "$sim"
fi
axe tap --label Tab --wait-timeout 4 --udid "$sim" > "$receipts/toolbar-tap.log" 2>&1
# shellcheck disable=SC2016
gtimeout 12 bash -c 'until [[ $(wc -c < "$1") -ge 2 ]]; do sleep .1; done' _ "$dir/tab-bytes.out"
sleep .4
test "$(od -An -tu1 "$dir/tab-bytes.out" | xargs)" = '9 9'
type_text 'exit 0'
key 40
wait_file shell.status 12
grep -qx 0 "$dir/shell.status"
test -f "$dir/shell.err" && test ! -s "$dir/shell.err"
printf 'PASS Zsh functions and command/path completion via %s (%s)\n' "$engine" "$completion_key"
