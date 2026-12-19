#!/usr/bin/env bash
# Link a WASI command with the process overlay.
set -euo pipefail
unset CDPATH
spawn_only=false
if [[ ${1:-} == --spawn ]]; then
  spawn_only=true
  shift
fi
stack_size=
if [[ ${1:-} == --stack-size=* ]]; then
  if [[ ! $1 =~ ^--stack-size=[1-9][0-9]*$ ]]; then
    echo 'Expected a positive stack size in bytes.' >&2
    exit 2
  fi
  stack_size=${1#*=}
  shift
fi
if (( $# < 2 )); then
  echo "Usage: $0 [--spawn] [--stack-size=BYTES] NEW_OUTPUT.wasm INPUT.c|INPUT.o|INPUT.a ..." >&2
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
  version=$("$opt" --version)
  if ! grep -Eq '^wasm-opt version 133([[:space:]]|$)' <<<"$version"; then
    printf 'Expected wasm-opt version 133, got "%s" from %s. Set WASM_OPT to the Binaryen 133 wasm-opt executable.\n' "$version" "$opt" >&2
    exit 1
  fi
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
module=$work/guest.wasm
process_flags=(-DASHELL_WASI_IMAGE_SPAWN)
process_sources=("${ashell_wasi_process_sources[@]}")
link_flags=("${ashell_wasi_process_ldflags[@]}")
if [[ -n $stack_size ]]; then
  link_flags+=("-Wl,-z,stack-size=$stack_size")
fi
if ! "$spawn_only"; then
  process_flags+=(-DASHELL_WASI_IMAGE_EXEC)
  process_sources+=("${ashell_wasi_fork_sources[@]}")
  link_flags+=("${ashell_wasi_fork_ldflags[@]}")
  ashell_wasi_libs+=(-lsetjmp)
fi
"$CC" --target=wasm32-wasip1 --sysroot="$WASI_SDK_PATH/share/wasi-sysroot" \
  -O2 "${ashell_wasi_cppflags[@]}" "${process_flags[@]}" "$@" "${process_sources[@]}" \
  "${link_flags[@]}" "${ashell_wasi_libs[@]}" -o "$module"

if "$spawn_only"; then
  (set -o noclobber; cat "$module" > "$output")
  exit
fi
"$opt" "$module" -O2 --asyncify --pass-arg=asyncify-imports@ashell_v1.process_fork \
  -o "$work/async.wasm"
rustup run "$(<"$here/rust-toolchain-version")" cargo run --locked --release \
  --manifest-path "$here/fork-profile/Cargo.toml" -- "$work/async.wasm" "$output"
