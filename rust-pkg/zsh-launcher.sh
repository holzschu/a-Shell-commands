#!/bin/sh
# iOS app container paths are known only at launch.
share=$HOME/Documents/share/zsh
export FPATH="$share/functions${FPATH:+:$FPATH}"
export PATH="$share/scripts:$PATH"
engine=${ASHELL_ZSH_ENGINE:-wasmkit}
case $engine in
    wasm|wasmkit) "$engine" "$HOME/Documents/bin/zsh.wasm3" "$@" ;;
    *) printf 'zsh: ASHELL_ZSH_ENGINE must be wasmkit or wasm\n' >&2; exit 2 ;;
esac
