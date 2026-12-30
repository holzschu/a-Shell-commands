#!/usr/bin/env bash
# Build the SDK's post-link tools and collect notices on a packaging host.
set -euo pipefail
export LC_ALL=C
unset CDPATH CCC_OVERRIDE_OPTIONS
if (( $# != 1 )); then
  echo "Usage: $0 NEW_BUILD_DIR" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd -P)
sdk=$(cd "${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34.0}" && pwd -P)
if ! IFS= read -r version < "$sdk/VERSION" || [[ $version != 34.0 ]]; then
  echo "WASI_SDK_PATH must point to WASI SDK 34.0." >&2
  exit 1
fi
mkdir -- "$1"
work=$(cd "$1" && pwd -P)

fetch() {
  local url=$1 file=$2 hash=$3
  curl -fsSL --retry 3 "$url" -o "$file"
  printf '%s  %s\n' "$hash" "$file" | shasum -a 256 -c >&2
}

binaryen=fba5005a132d85d578be5bd010e0487ed8e2ce3e # version_133
libc=2e6fb9d8ee0cdf9e431fbcabe8af3115de000a13 # wasi-sdk-34 src/wasi-libc
llvm=895aa2c896ada719451be2e3673c83da8ddf1141 # wasi-sdk-34 src/llvm-project
licenses=$work/payload/licenses/postlink
mkdir -p "$licenses"/{binaryen,wasi-libc,rust,crates} "$work/payload/tools" "$work/source"
fetch "https://codeload.github.com/WebAssembly/binaryen/tar.gz/$binaryen" \
  "$work/binaryen.tar.gz" 02ac4342e030c85a1849f3d0094c04cfa04c9ec11e5978f70349a588a659eac5
fetch "https://codeload.github.com/WebAssembly/wasi-libc/tar.gz/$libc" \
  "$work/wasi-libc.tar.gz" f25ccd526235f7b351f9b49451b75fdd8e23250b9ad8fc9f8f2a19f517a4892f
fetch "https://raw.githubusercontent.com/llvm/llvm-project/$llvm/LICENSE.TXT" \
  "$licenses/llvm.txt" 8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee
tar -xzf "$work/binaryen.tar.gz" -C "$work/source"
tar -xzf "$work/wasi-libc.tar.gz" -C "$work/source"
bin_src=$work/source/binaryen-$binaryen
libc_src=$work/source/wasi-libc-$libc
cp "$bin_src/LICENSE" "$licenses/binaryen/LICENSE"
cp "$bin_src/third_party/FP16/LICENSE" "$licenses/binaryen/FP16.txt"
cp "$bin_src/third_party/llvm-project/include/llvm/LICENSE.TXT" "$licenses/binaryen/llvm.txt"
cp "$bin_src/third_party/llvm-project/include/llvm/Support/LICENSE.TXT" "$licenses/binaryen/llvm-support.txt"
cp "$libc_src"/LICENSE* "$licenses/wasi-libc/"
cp "$libc_src/libc-bottom-half/cloudlibc/LICENSE" "$licenses/wasi-libc/cloudlibc.txt"
cp "$libc_src/libc-top-half/musl/COPYRIGHT" "$licenses/wasi-libc/musl.txt"
cp "$libc_src/fts/musl-fts/COPYING" "$licenses/wasi-libc/musl-fts.txt"
cp "$libc_src/dlmalloc/src/dlmalloc.c" "$libc_src/emmalloc/emmalloc.c" "$licenses/wasi-libc/"

patch -f -d "$bin_src" -p1 < "$here/binaryen-wasi.patch"
# Use standard exception instructions and link the WASI SDK unwinder explicitly.
# Reserve the same 5 MiB C++ stack as Binaryen's upstream Emscripten build.
cmake -S "$bin_src" -B "$work/cmake" -G Ninja \
  "-DCMAKE_TOOLCHAIN_FILE=$sdk/share/cmake/wasi-sdk-p1.cmake" \
  -DCMAKE_BUILD_TYPE=MinSizeRel -DBUILD_TESTS=OFF -DBUILD_SHARED_LIBS=OFF \
  -DBUILD_LLVM_DWARF=OFF \
  '-DCMAKE_CXX_FLAGS=-fwasm-exceptions' \
  '-DCMAKE_EXE_LINKER_FLAGS=-fwasm-exceptions -lunwind -Wl,-z,stack-size=5242880,--strip-all' >&2
nice -n 15 cmake --build "$work/cmake" --target wasm-opt --parallel 4 >&2
opt=$work/cmake/bin/wasm-opt
if [[ ! -f $opt && -f $opt.wasm ]]; then
  opt=$opt.wasm
fi
wasm-tools validate -f wasm2,-simd,exceptions,-legacy-exceptions,-threads "$opt"
wasm-tools print --skeleton "$opt" > "$work/wasm-opt.wat"
if grep -E '^  \(import ' "$work/wasm-opt.wat" | grep -v '^  (import "wasi_snapshot_preview1" '; then
  echo 'Unexpected non-WASI import in the SDK optimizer' >&2
  exit 1
fi

indexer=$(bash "$here/build-indexer.sh" "$work/cargo")
wasm-tools validate -f wasm2,-simd "$indexer"
toolchain=$(<"$here/../rust-toolchain-version")
manifest=$here/../fork-profile/Cargo.toml
sysroot=$(rustup run "$toolchain" rustc --print sysroot)
cp "$sysroot/share/doc/rust/COPYRIGHT-library.html" "$licenses/rust/"
cp "$sysroot/share/doc/rust"/licenses/*.txt "$licenses/rust/"
rustup run "$toolchain" cargo metadata --offline --locked --format-version 1 \
  --filter-platform wasm32-wasip1 --manifest-path "$manifest" |
  jq -r '.packages[] | select(.source != null) | [.name, .version, .manifest_path] | @tsv' > "$work/crates.tsv"
while IFS=$'\t' read -r name version crate; do
  notice_dir=$licenses/crates/$name-$version
  mkdir "$notice_dir"
  cp "${crate%/*}"/LICENSE* "$notice_dir/"
done < "$work/crates.tsv"

install -m 644 "$here/../fork-profile/LICENSE" "$licenses/ashell.txt"
tools=$work/payload/tools
install -m 755 "$here/ashell-postlink" "$tools/ashell-postlink"
install -m 644 "$opt" "$tools/wasm-opt.wasm"
install -m 644 "$indexer" "$tools/ashell-fork-profile.wasm"
{
  printf 'binaryen=133\nbinaryen_commit=%s\nwasi_sdk=34.0\nrust=%s\n' "$binaryen" "$toolchain"
  printf '%s\n' 'ashell-fork-profile.wasm and ashell-postlink: BSD-3-Clause (ashell.txt)'
  (cd "$here" && shasum -a 256 binaryen-wasi.patch ashell-postlink ../fork-profile/Cargo.lock ../fork-profile/src/main.rs)
} > "$licenses/SOURCES"
printf '%s\n' "$work/payload"
