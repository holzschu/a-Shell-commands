#!/bin/sh
ASHELL_BASH_BOOKMARKS=$(showmarks 2>/dev/null) || ASHELL_BASH_BOOKMARKS=
export ASHELL_BASH_BOOKMARKS
image="$HOME/Documents/bin/bash.wasm3"
if [ ! -f "$image" ]; then image="$HOME/Documents/bin/bash.wasm"; fi
wasmkit "$image" "$@"
