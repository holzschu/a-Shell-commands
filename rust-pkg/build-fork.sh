#!/usr/bin/env bash
# Link a WASI command with the process overlay.
set -euo pipefail
unset CDPATH
spawn_only=false
if [[ ${1:-} == --spawn ]]; then
  spawn_only=true
  shift
fi
if (( $# < 2 )); then
  echo "Usage: $0 [--spawn] NEW_OUTPUT.wasm INPUT.c|INPUT.o|INPUT.a ..." >&2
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
if ! "$spawn_only"; then
  "$opt" --version | grep -Eq '^wasm-opt version 133([[:space:]]|$)'
fi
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
process_flags=(-DASHELL_WASI_IMAGE_SPAWN)
process_sources=("$overlay"/{process,signals,fd-flags,resources,identity}.c "$here/root.c" "$here/permissions.c")
link_flags=("-Wl,--wrap=fcntl,--wrap=chdir,--wrap=getcwd,--wrap=chmod,--wrap=fchmod"
  "-Wl,--wrap=ashell_process_spawn_at"
  "-Wl,--wrap=stat,--wrap=lstat,--wrap=fstat,--wrap=fstatat"
  "-Wl,--wrap=open,--wrap=openat,--wrap=creat,--wrap=mkdir,--wrap=mkdirat"
  "-Wl,--wrap=__wasilibc_find_abspath,--wrap=__wasilibc_find_relpath"
  "-Wl,--wrap=__wasilibc_find_relpath_alloc,--undefined=__wasilibc_find_relpath_alloc")
if ! "$spawn_only"; then
  process_flags+=(-DASHELL_WASI_IMAGE_EXEC)
  process_sources+=("$overlay"/{fork,accounts}.c)
  link_flags+=("-Wl,--export=__stack_pointer,--wrap=ashell_process_exec_at")
  ashell_wasi_libs+=(-lsetjmp)
fi
"$CC" -O2 "${ashell_wasi_cppflags[@]}" "${process_flags[@]}" "$@" "${process_sources[@]}" \
  "${link_flags[@]}" "${ashell_wasi_libs[@]}" -o "$module"

if "$spawn_only"; then
  (set -o noclobber; cat "$module" > "$output")
  exit
fi
"$opt" "$module" -O2 --asyncify --pass-arg=asyncify-imports@ashell_v1.process_fork \
  -o "$work/async.wasm"
rustup run "$(<"$here/rust-toolchain-version")" cargo run --locked --release \
  --manifest-path "$here/fork-profile/Cargo.toml" -- "$work/async.wasm" "$output"
