#!/usr/bin/env bash
# Build the indexer guest on the SDK packaging host.
set -euo pipefail
unset CDPATH
if (( $# != 1 )); then
  echo "Usage: $0 CARGO_TARGET_DIR" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd -P)
mkdir -p -- "$1"
target=$(cd "$1" && pwd -P)
toolchain=$(<"$here/../rust-toolchain-version")

RUSTC=$(rustup which --toolchain "$toolchain" rustc) \
CARGO_PROFILE_RELEASE_OPT_LEVEL=z \
CARGO_PROFILE_RELEASE_LTO=fat \
CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 \
CARGO_PROFILE_RELEASE_DEBUG=0 \
CARGO_PROFILE_RELEASE_STRIP=symbols \
  rustup run "$toolchain" cargo build --locked --release \
    --target wasm32-wasip1 --target-dir "$target" \
    --manifest-path "$here/../fork-profile/Cargo.toml" >&2
printf '%s\n' "$target/wasm32-wasip1/release/ashell-fork-profile.wasm"
