#!/usr/bin/env bash
# Stage a local pkg catalog, or prepare the pin for an existing release URL.
set -euo pipefail
unset CDPATH
if [[ $# -lt 2 || $# -gt 3 || -e $2 || -L $2 ]]; then
  echo "Usage: $0 ARCHIVE_DIRECTORY NEW_CATALOG_DIRECTORY [PUBLISHED_HTTPS_URL]" >&2
  exit 2
fi
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
inputs=$(cd "$1" && pwd -P)
catalog=$2
archive=ashell-posix-sdk.tar.gz
url=${3:-sdk/$archive}
if [[ $# == 3 && ( $url != https://* || $url == *[[:space:]]* ) ]]; then
  echo "Expected a published HTTPS asset URL" >&2
  exit 2
fi
# Verify the builder's receipt before writing any catalog files.
expected=$(awk -v asset="$archive" 'NF == 2 && $2 == asset { print $1 }' "$inputs/$archive.sha256")
actual=$(shasum -a 256 "$inputs/$archive")
if [[ ${actual%% *} != "$expected" ]]; then
  echo "SDK archive does not match its SHA-256 sidecar" >&2
  exit 1
fi
# If preparing a release pin, prove the published bytes match the CI asset.
if [[ $# == 3 ]]; then
  digest=$(curl --fail --location --silent --show-error "$url" | shasum -a 256)
  if [[ ${digest%% *} != "$expected" ]]; then
    echo "Published SDK archive does not match the local artifact" >&2
    exit 1
  fi
fi
mkdir "$catalog"
mkdir "$catalog/"{packages,uninstall,sdk}
printf 'llvm-22\n' > "$catalog/list"
cp "$repo/rust-pkg/device-sdk/catalog/packages/llvm-22" "$catalog/packages/"
cp "$repo/rust-pkg/device-sdk/catalog/uninstall/llvm-22" "$catalog/uninstall/"
cp "$inputs/$archive" "$catalog/sdk/"
printf '%s  %s\n' "$expected" "$archive" > "$catalog/sdk/$archive.sha256"
printf '%s %s\n' "$expected" "$url" > "$catalog/sdk/llvm-22"
