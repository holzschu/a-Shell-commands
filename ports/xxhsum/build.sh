#!/usr/bin/env bash
set -euo pipefail
unset CDPATH
export LC_ALL=C

here=$(cd -- "$(dirname "$0")" && pwd)
out=${1:?usage: build.sh NEW_OUTPUT_DIRECTORY [SOURCE_ARCHIVE]}
archive=xxhash-0.8.4.tar.gz
mkdir -- "$out"
out=$(cd -- "$out" && pwd)
if [[ $# -ge 2 ]]; then
    cp -- "$2" "$out/$archive"
else
    curl -fsSL --retry 2 https://codeload.github.com/Cyan4973/xxHash/tar.gz/refs/tags/v0.8.4 \
        -o "$out/$archive"
fi
cd "$out"
shasum -a 256 -c "$here/checksums"
tar -xf "$archive"

# shellcheck source=../../rust-pkg/wasi-env.sh
source "$here/../../rust-pkg/wasi-env.sh" "$out" || exit
# The upstream target passes these inputs only to its final link.
make -C xxHash-0.8.4 CC="$CC" AR="$AR" CPPFLAGS="$CPPFLAGS" \
    LDFLAGS="${ashell_wasi_process_ldflags[*]}" \
    LDLIBS="${ashell_wasi_process_sources[*]} $LIBS" EXT=.wasm xxhsum
cp xxHash-0.8.4/xxhsum.wasm .
wasm-tools validate xxhsum.wasm
shasum -a 256 xxhsum.wasm | tee SHA256SUMS
