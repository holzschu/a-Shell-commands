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

# Rust panic locations retain the packaging host's registry path even after
# stripping symbols. Encode the argument so Cargo homes with spaces work.
registry=${CARGO_HOME:-$HOME/.cargo}/registry/src
flags=${RUSTFLAGS:-}
flags=${CARGO_ENCODED_RUSTFLAGS:-${flags// /$'\x1f'}}
CARGO_ENCODED_RUSTFLAGS="${flags:+$flags$'\x1f'}--remap-path-prefix=$registry=/cargo/registry/src" \
RUSTC=$(rustup which --toolchain "$toolchain" rustc) \
CARGO_PROFILE_RELEASE_OPT_LEVEL=z \
CARGO_PROFILE_RELEASE_LTO=fat \
CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 \
CARGO_PROFILE_RELEASE_DEBUG=0 \
CARGO_PROFILE_RELEASE_STRIP=symbols \
  rustup run "$toolchain" cargo build --locked --release \
    --target wasm32-wasip1 --target-dir "$target" \
    --manifest-path "$here/../fork-profile/Cargo.toml" >&2
indexer=$target/wasm32-wasip1/release/ashell-fork-profile.wasm
if LC_ALL=C grep -aFq "$registry/" "$indexer"; then
  echo 'The fork indexer contains the build host registry path.' >&2
  exit 1
fi
printf '%s\n' "$indexer"
