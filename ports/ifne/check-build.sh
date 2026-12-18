#!/usr/bin/env bash
# Build the real port with a Clang that defaults to the old target and lacks a sysroot.
set -euo pipefail
unset CDPATH

here=$(cd "$(dirname "$0")" && pwd)
archive=${1:?pass the cached moreutils-0.70.tar.xz}
sdk=$(cd "${WASI_SDK_PATH:?set WASI_SDK_PATH}" && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-ifne-check.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
custom="$work/custom SDK"
mkdir -p "$custom/bin" "$custom/share"

ln -s "$sdk/share/wasi-sysroot" "$custom/share/wasi-sysroot"
# Isolate compiler defaults. The real Clang still compiles and links the port.
export IFNE_CHECK_CLANG="$sdk/bin/clang"
cat > "$custom/bin/clang" <<'CLANG'
#!/bin/sh
exec "$IFNE_CHECK_CLANG" --no-default-config --target=wasm32-wasi "$@"
CLANG
chmod +x "$custom/bin/clang"
cp "$sdk/VERSION" "$custom/VERSION"

if ! WASI_SDK_PATH="$custom" \
    bash "$here/build.sh" "$work/out" "$archive" 2>"$work/compiler.log"; then
    cat "$work/compiler.log" >&2
    exit 1
fi
if grep -F "warning: argument '--target=wasm32-wasi'" "$work/compiler.log"; then
    exit 1
fi
wasm-tools print "$work/out/ifne.wasm" > "$work/ifne.wat"
grep -Fq '(import "ashell_v1" "process_spawn_at"' "$work/ifne.wat"
grep -Fq '(import "ashell_v1" "process_wait"' "$work/ifne.wat"
echo 'ifne builds with the selected SDK sysroot and Preview 1 target'
