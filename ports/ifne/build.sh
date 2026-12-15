#!/usr/bin/env bash
set -euo pipefail
unset CDPATH
export LC_ALL=C

here=$(cd -- "$(dirname "$0")" && pwd)
out=${1:?usage: build.sh NEW_OUTPUT_DIRECTORY [SOURCE_ARCHIVE]}
archive=moreutils-0.70.tar.xz
mkdir -- "$out"
out=$(cd -- "$out" && pwd)
if [[ $# -ge 2 ]]; then
    cp -- "$2" "$out/$archive"
else
    curl -fsSL --retry 2 https://deb.debian.org/debian/pool/main/m/moreutils/moreutils_0.70.orig.tar.xz \
        -o "$out/$archive"
fi
cd "$out"
shasum -a 256 -c "$here/checksums"
tar -xf "$archive"
patch -d moreutils-0.70 -p1 -f -F 0 < "$here/posix-spawn.patch"

# shellcheck source=../../rust-pkg/wasi-env.sh
source "$here/../../rust-pkg/wasi-env.sh" "$out" || exit
overlay=$ASHELL_WASI_OVERLAY
# A spawn-only command needs the process overlay without Asyncify or a fork index.
"$CC" -O2 "${ashell_wasi_cppflags[@]}" -DASHELL_WASI_IMAGE_SPAWN moreutils-0.70/ifne.c \
    "$overlay"/{process,signals,fd-flags}.c -Wl,--wrap=fcntl "${ashell_wasi_libs[@]}" -o ifne.wasm
wasm-tools validate ifne.wasm
shasum -a 256 ifne.wasm | tee SHA256SUMS
