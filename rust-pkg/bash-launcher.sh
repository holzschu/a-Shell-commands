#!/bin/sh
ASHELL_BASH_BOOKMARKS=$(showmarks 2>/dev/null) || ASHELL_BASH_BOOKMARKS=
export ASHELL_BASH_BOOKMARKS
image="$HOME/Documents/bin/bash.wasm3"
# pkg owns the .wasm3 payload. Manual copies may use either suffix.
manual="$HOME/Documents/bin/bash.wasm"
if [ ! -f "$image" ] || { [ ! -f "$HOME/Documents/.pkg/bash" ] &&
    [ -f "$manual" ] && [ "$manual" -nt "$image" ]; }; then
    image=$manual
fi
wasmkit "$image" "$@"
