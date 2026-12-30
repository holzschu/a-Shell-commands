#!/bin/sh
# iOS app container paths are known only at launch.
share=$HOME/Documents/share/zsh
export FPATH="$share/functions${FPATH:+:$FPATH}"
if [ -d "$share/scripts" ]; then export PATH="$share/scripts:$PATH"; fi
if [ -z "${ZDOTDIR+x}" ] && [ -f "$HOME/Documents/.zshrc" ] &&
    [ ! -e "$HOME/.zshenv" ] && [ ! -e "$HOME/.zprofile" ] && [ ! -e "$HOME/.zshrc" ] &&
    [ ! -e "$HOME/.zlogin" ] && [ ! -e "$HOME/.zlogout" ]; then
    export ZDOTDIR="$HOME/Documents"
fi
image="$HOME/Documents/bin/zsh.wasm3"
# pkg owns the .wasm3 payload. Manual copies may use either suffix.
manual="$HOME/Documents/bin/zsh.wasm"
if [ ! -f "$image" ] || { [ ! -f "$HOME/Documents/.pkg/zsh" ] &&
    [ -f "$manual" ] && [ "$manual" -nt "$image" ]; }; then
    image=$manual
fi
# The app resolves the bookmarks. Pass a snapshot, never shell source.
ASHELL_ZSH_BOOKMARKS=$(showmarks 2>/dev/null) || ASHELL_ZSH_BOOKMARKS=
export ASHELL_ZSH_BOOKMARKS
engine=${ASHELL_ZSH_ENGINE:-wasmkit}
case $engine in
    wasm|wasmkit) "$engine" "$image" "$@" ;;
    *) printf 'zsh: ASHELL_ZSH_ENGINE must be wasmkit or wasm\n' >&2; exit 2 ;;
esac
