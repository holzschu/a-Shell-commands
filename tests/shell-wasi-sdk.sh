#!/usr/bin/env bash
# Build the real shell recipe with no Clang config, using cached release archives.
set -euo pipefail
unset CDPATH

repo=$(cd "$(dirname "$0")/.." && pwd)
name=${1:?usage: shell-wasi-sdk.sh bash|zsh SOURCE_CACHE NEW_TEST_DIRECTORY}
export SHELL_SOURCE_CACHE
SHELL_SOURCE_CACHE=$(cd "${2:?missing source cache}" && pwd -P)
work=${3:?missing new test directory}
case $name in
  bash) recipe=gnu-bash.sh ;;
  zsh) recipe=zsh.sh ;;
  *) exit 2 ;;
esac
sdk=$(cd "${WASI_SDK_PATH:?set WASI_SDK_PATH}" && pwd -P)
overlay=${ASHELL_SOURCE:?set ASHELL_SOURCE to the pinned overlay checkout}
pin=$(<"$repo/rust-pkg/process-overlay-version")

mkdir "$work"
work=$(cd "$work" && pwd -P)
custom=$work/sdk
mkdir -p "$custom/bin" "$custom/share" "$work/bin" "$work/build"
ln -s "$sdk/share/wasi-sysroot" "$custom/share/wasi-sysroot"
cp "$sdk/VERSION" "$custom/VERSION"
for tool in ar ranlib nm strip; do
  ln -s "$sdk/bin/llvm-$tool" "$custom/bin/llvm-$tool"
done
export SHELL_SDK_BIN="$sdk/bin" SHELL_CC_LOG="$work/clang.log"
cat > "$custom/bin/clang" <<'CLANG'
#!/bin/sh
printf '%s\n' "$*" >> "$SHELL_CC_LOG"
exec "$SHELL_SDK_BIN/${0##*/}" --no-default-config --target=x86_64-unknown-linux-gnu "$@"
CLANG
chmod +x "$custom/bin/clang"
ln -s clang "$custom/bin/clang++"

# Substitute local files for downloads. The recipes still verify their digests.
cat > "$work/bin/curl" <<'CURL'
#!/bin/sh
set -eu
while [ "$#" -gt 0 ]; do
  case $1 in
    https://*) archive=${1##*/} ;;
    -o) shift; output=$1 ;;
  esac
  shift
done
exec cp "$SHELL_SOURCE_CACHE/${archive:?missing archive URL}" "${output:?missing output path}"
CURL
chmod +x "$work/bin/curl"

export PATH="$work/bin:$PATH" WASI_SDK_PATH="$custom"
export CARGO_NET_OFFLINE=true UV_OFFLINE=1
if ! bash "$repo/rust-pkg/$recipe" "$work/catalog" "$work/build" "$overlay" "$pin" > "$work/recipe.log" 2>&1; then
  cat "$work/recipe.log" >&2
  exit 1
fi
artifact=$(jq -er '.sha256' "$work/catalog/receipts/$name.json")
wasm-tools validate "$work/catalog/artifacts/$artifact.wasm"
echo "PASS $name built with the selected SDK sysroot and Preview 1 target"
