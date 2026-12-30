#!/usr/bin/env bash
# Verify the pinned Samurai source before qualifying a packaged SDK.
set -euo pipefail
export LC_ALL=C
unset CDPATH

if [[ $# != 2 ]]; then
  echo "Usage: $0 RELEASE_ARCHIVES_DIR SDK_ARCHIVE" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
inputs=$1
sdk_archive=$2
archive=samurai-1.3.tar.gz
sha=$(awk -v file="$archive" '$2 == file { print $1 }' "$here/../../ports/full-source/checksums")
if [[ ! $sha =~ ^[0-9a-f]{64}$ ]]; then
  echo "Expected exactly one SHA-256 pin for $archive" >&2
  exit 2
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-device-sdk-samurai.XXXXXXXX")
trap 'rm -rf "${work:?}"' EXIT
source_archive=$inputs/$archive
if [[ ! -f $source_archive ]]; then
  source_archive=$work/$archive
  curl --fail --silent --show-error --location --retry 3 \
    "https://github.com/michaelforney/samurai/releases/download/1.3/$archive" -o "$source_archive"
fi
printf '%s  %s\n' "$sha" "$source_archive" | shasum -a 256 -c
tar -xzf "$source_archive" -C "$work"
bash "$here/check-build.sh" --samurai "$inputs" "$sdk_archive" "$work/samurai-1.3"
