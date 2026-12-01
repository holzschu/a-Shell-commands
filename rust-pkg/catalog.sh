#!/usr/bin/env bash
# Build every requested pin even when another package fails; return nonzero on failure.
set -eu
if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "Usage: $0 CATALOG_DIRECTORY BUILD_CACHE_DIRECTORY [supported|ast-grep]" >&2
  exit 2
fi
builder="$(dirname "$0")/build.py"
catalog=$1
cache=$2
status=0

build() {
  local crate=$1 version=$2 binary=$3
  shift 3
  uv run "$builder" "$crate" --version "$version" --bin "$binary" \
    --name "rust-$binary" --source "$catalog" --cache "$cache" "$@" || status=1
}

case ${3:-supported} in
  supported)
    build numbat-cli 1.24.0 numbat
    build sd 1.0.0 sd
    build coreutils 0.13.0 coreutils --no-default-features --features feat_wasm
    ;;
  ast-grep)
    # Explicit probe: the upstream CLI does not currently compile for WASI.
    build ast-grep 0.51.3 ast-grep
    ;;
  *) echo "Unknown catalog target: $3" >&2; exit 2 ;;
esac
exit "$status"
