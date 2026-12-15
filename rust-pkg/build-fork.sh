#!/usr/bin/env bash
# Build an indexed WASI command with the process overlay.
set -euo pipefail
unset CDPATH
if (( $# < 2 )); then
  echo "Usage: $0 NEW_OUTPUT.wasm INPUT.c|INPUT.o|INPUT.a ..." >&2
  exit 2
fi
output=$1
shift
if [[ -e "$output" || -L "$output" ]]; then
  echo "Output already exists: $output" >&2
  exit 1
fi
here=$(cd "$(dirname "$0")" && pwd)
opt=${WASM_OPT:-wasm-opt}
"$opt" --version | grep -Eq '^wasm-opt version 133([[:space:]]|$)'
work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-fork.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
for source in "$@"; do
  # Clang can expand a response file even when only the basename starts with @.
  if [[ $source == @* || ${source##*/} == @* ]]; then
    echo "Rename the input that starts with @: $source" >&2
    exit 2
  fi
  if [[ $source == -* || ! -f $source || ( $source != *.c && $source != *.o && $source != *.a ) ]]; then
    echo "Expected a C source, object or archive: $source" >&2
    exit 2
  fi
done
# shellcheck source=./wasi-env.sh
source "$here/wasi-env.sh" "$work" || exit
overlay=$ASHELL_WASI_OVERLAY
module=$work/guest.wasm
"$CC" -O2 "${ashell_wasi_cppflags[@]}" -DASHELL_WASI_IMAGE_EXEC -DASHELL_WASI_IMAGE_SPAWN "$@" \
  "$overlay"/{process,signals,fork,accounts,resources,cwd,fd-flags}.c "$here/permissions.c" \
  -Wl,--wrap=fcntl,--wrap=chdir,--wrap=chmod,--wrap=fchmod \
  -Wl,--wrap=__wasilibc_find_relpath,--wrap=__wasilibc_find_relpath_alloc \
  -Wl,--export=__stack_pointer "${ashell_wasi_libs[@]}" -lsetjmp -o "$module"
"$opt" "$module" -O2 --asyncify --pass-arg=asyncify-imports@ashell_v1.process_fork \
  -o "$work/async.wasm"
rustup run "$(<"$here/rust-toolchain-version")" cargo run --locked --release \
  --manifest-path "$here/fork-profile/Cargo.toml" -- "$work/async.wasm" "$output"
