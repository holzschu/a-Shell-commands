#!/bin/bash
# Run against the booted Simulator's focused main app terminal.
set -euo pipefail
if [[ $# != 5 ]]; then
    printf 'usage: %s SIMULATOR BUNDLE wasm|wasmkit ZSH.wasm RECEIPTS\n' "$0" >&2
    exit 2
fi
sim=$1 bundle=$2 engine=$3 image=$4 receipts=$5
case $engine in wasm|wasmkit) ;; *) exit 2 ;; esac
data=$(xcrun simctl get_app_container "$sim" "$bundle" data)
trial=zsh-zle-$engine-$$
dir=$data/Documents/$trial
mkdir "$dir" "$receipts"
archive() {
    rc=$?
    cp "$dir"/* "$receipts/" || :
    exit "$rc"
}
trap archive EXIT
cp "$image" "$dir/zsh.wasm"
shasum -a 256 "$image" > "$receipts/image.sha256"
# shellcheck disable=SC2016
printf '%s\n' 'cd "${0%/*}" || exit 125' 'export ZDOTDIR="$PWD" TERM=xterm-256color' \
    "$engine ./zsh.wasm -di 2> shell.err" 'printf "%s\n" "$?" > shell.status' > "$dir/run.sh"
# shellcheck disable=SC2016
printf '%s\n' 'unset HISTFILE' 'PS1="zsh-input%# "' \
    'print -r -- "$ZSH_VERSION:$TERM:$options[interactive]:$options[zle]" > interactive.start' > "$dir/.zshrc"

wait_file() {
    # shellcheck disable=SC2016
    gtimeout "$2" bash -c 'until [ -s "$1" ]; do sleep .1; done' _ "$dir/$1"
}
key() { axe key "$1" --udid "$sim"; }
line() { axe type "$1" --layout us --udid "$sim"; key 40; }
line "dash ~/Documents/$trial/run.sh"
wait_file interactive.start 15
grep -qx '5.9.2:xterm-256color:on:on' "$dir/interactive.start"
axe type 'print -r > zle.out -- ZLE-Xok' --layout us --udid "$sim"
for code in 80 80 42 40; do sleep 1; key "$code"; done
wait_file zle.out 8
grep -qx ZLE-ok "$dir/zle.out"
line 'exit 0'
wait_file shell.status 8
grep -qx 0 "$dir/shell.status"
test -f "$dir/shell.err" && test ! -s "$dir/shell.err"
printf 'PASS Zsh ZLE via %s\n' "$engine"
