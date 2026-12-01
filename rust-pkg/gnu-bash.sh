#!/usr/bin/env bash
# Build upstream GNU Bash as a standalone GPL pkg payload, never as an app resource.
set -euo pipefail
if [ "$#" != 4 ]; then
  printf 'Usage: %s CATALOG WORK_DIRECTORY APP_OVERLAY_DIRECTORY APP_OVERLAY_COMMIT\n' "$0" >&2
  exit 2
fi
catalog=$1
work=$2
overlay=$3
overlay_commit=$4
sdk=${WASI_SDK_PATH:?set WASI_SDK_PATH to pinned WASI SDK 34}
wasm_opt=${WASM_OPT:?set WASM_OPT to pinned Binaryen 133}
recipe_dir=$(cd "$(dirname "$0")" && pwd)
rust_toolchain=$(<"$recipe_dir/rust-toolchain-version")
version=5.3
source_digest=0d5cd86965f869a26cf64f4b71be7b96f90a3ba8b3d74e27e8e9d9d5550f31ba
source_url="https://ftp.gnu.org/gnu/bash/bash-$version.tar.gz"
[[ "$overlay_commit" =~ ^[0-9a-f]{40}$ ]]
for path in "$catalog" "$work" "$overlay" "$sdk" "$wasm_opt" "$recipe_dir"; do [[ "$path" = /* && "$path" != *[[:space:]]* ]]; done
overlay_repo=$(git -C "$overlay" rev-parse --show-toplevel)
[[ $(git -C "$overlay_repo" rev-parse HEAD) = "$overlay_commit" ]]
if [[ ! "$overlay" -ef "$overlay_repo/wasm-process" ]]; then
  printf '%s\n' 'APP_OVERLAY_DIRECTORY must name the pinned repository wasm-process directory.' >&2
  exit 1
fi
if ! IFS= read -r sdk_version < "$sdk/VERSION" || [[ "$sdk_version" != 34.0 ]]; then
  printf '%s\n' 'WASI_SDK_PATH must point to WASI SDK 34.0.' >&2
  exit 1
fi
"$wasm_opt" --version | grep -Eq '^wasm-opt version 133([[:space:]]|$)'
mkdir -p "$work"
exec 3>&1 >"$work/build.log" 2>&1
trap 'tail -n 80 "$work/build.log" >&3' EXIT
run=$(mktemp -d "$work/bash.XXXXXXXX")
# Compile the same tracked bytes that this package ships as corresponding source.
git -C "$overlay_repo" archive --format=tar "$overlay_commit" LICENSE wasm-process > "$run/ashell-overlay.tar"
tar -xf "$run/ashell-overlay.tar" -C "$run"
overlay="$run/wasm-process"
archive="$work/bash-$version.tar.gz"
if [[ ! -f "$archive" ]]; then
  curl --fail --silent --show-error --location --retry 3 --max-time 120 "$source_url" -o "$run/bash-$version.tar.gz"
  printf '%s  %s\n' "$source_digest" "$run/bash-$version.tar.gz" | shasum -a 256 -c
  mv "$run/bash-$version.tar.gz" "$archive"
fi
printf '%s  %s\n' "$source_digest" "$archive" | shasum -a 256 -c
tar -xzf "$archive" -C "$run"
source="$run/bash-$version"
export LC_ALL=C SOURCE_DATE_EPOCH=0

cc="$sdk/bin/clang"
cppflags=("-I$overlay/include" -D_DEFAULT_SOURCE -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID
  -D_WASI_EMULATED_MMAN -D_WASI_EMULATED_PROCESS_CLOCKS)
link_flags=-Wl,--wrap=fcntl,--wrap=chdir,--wrap=__wasilibc_find_relpath,--wrap=__wasilibc_find_relpath_alloc,--export=__stack_pointer
objects=()
for input in "$overlay"/*.c; do
  object="$run/$(basename "$input" .c).o"
  "$cc" "${cppflags[@]}" -O2 -DASHELL_WASI_IMAGE_EXEC -DASHELL_WASI_IMAGE_SPAWN \
    -DASHELL_WASI_SIGNAL_SAFEPOINTS -c "$input" -o "$object"
  objects+=("$object")
done
"$sdk/bin/llvm-ar" rcs "$run/libashell-process.a" "${objects[@]}"
if ! "$sdk/bin/llvm-nm" --defined-only "$run/libashell-process.a" | grep -E ' T __sanitizer_cov_trace_pc$' >/dev/null; then
  printf '%s\n' 'The pinned overlay must provide directed-signal safepoints.' >&2
  exit 1
fi
"$cc" -O2 -std=c17 -Wall -Wextra -Werror -c "$recipe_dir/wasi-main-envp.c" -o "$run/wasi-main-envp.o"

mkdir "$run/build"
cd "$run/build"
# SDK 34 implements allocating getcwd and plain SJLJ, not POSIX sigsetjmp.
# Configure cannot run those probes during cross-compilation.
bash_cv_getcwd_malloc=yes bash_cv_func_sigsetjmp=missing \
  CC="$cc" CC_FOR_BUILD=cc AR="$sdk/bin/llvm-ar" RANLIB="$sdk/bin/llvm-ranlib" \
  CPPFLAGS="${cppflags[*]}" \
  CFLAGS="-O2 -g0 -std=gnu17 -ffile-prefix-map=$run=/build -mllvm -wasm-enable-sjlj -fsanitize-coverage=trace-pc" \
  LDFLAGS="$link_flags" \
  LIBS="$run/libashell-process.a -lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-mman -lwasi-emulated-process-clocks -lsetjmp" \
  "$source/configure" --build="$(bash "$source/support/config.guess")" --host=wasm32-unknown-wasi \
  --disable-nls --enable-job-control --disable-readline --disable-net-redirections \
  --disable-process-substitution --disable-coprocesses --without-bash-malloc
# These upstream fallback branches omit headers used by the code they compile.
make -C lib/sh ADDON_CFLAGS="-include $PWD/config.h -include bashintl.h -include error.h" netopen.o
make -C lib/sh ADDON_CFLAGS='-include errno.h' winsize.o
make -j2 LDFLAGS="$link_flags $run/wasi-main-envp.o" bash

# Asyncify without optimization can exceed WasmKit's interpreter frame limit.
"$wasm_opt" bash -O2 --all-features --disable-compact-imports --asyncify \
  --pass-arg=asyncify-imports@ashell_v1.process_fork --translate-to-exnref -o "$run/bash.async.wasm"
CARGO_TARGET_DIR="$work/fork-profile-target" rustup run "$rust_toolchain" cargo run --locked --release \
  --manifest-path "$recipe_dir/fork-profile/Cargo.toml" -- --standard-eh "$run/bash.async.wasm" "$run/bash.wasm"

# Compare with a fresh extraction, then ship the exact release and build inputs.
mkdir -p "$run/pristine" "$catalog/sources"
tar -xzf "$archive" -C "$run/pristine"
diff -qr "$source" "$run/pristine/bash-$version"
sources="$catalog/sources"
cp "$archive" "$source/COPYING" "$recipe_dir/gnu-bash.sh" "$recipe_dir/wasi-main-envp.c" \
  "$recipe_dir/rust-toolchain-version" "$sources/"
mkdir -p "$sources/fork-profile/src"
cp "$recipe_dir/fork-profile/"{Cargo.toml,Cargo.lock} "$sources/fork-profile/"
cp "$recipe_dir/fork-profile/src/main.rs" "$sources/fork-profile/src/"
cp "$run/ashell-overlay.tar" "$sources/"
jq -n --arg version "$version" --arg source_url "$source_url" --arg archive_sha256 "$source_digest" \
  --arg overlay_commit "$overlay_commit" --arg overlay_url "https://github.com/demrom/a-shell/tree/$overlay_commit/wasm-process" \
  '{source:"GNU Bash",version:$version,source_url:$source_url,archive_sha256:$archive_sha256,overlay_commit:$overlay_commit,overlay_url:$overlay_url,wasi_sdk:34,binaryen:133,fork_profile:"standard-eh"}' \
  > "$run/provenance.json"
uv run "$recipe_dir/build.py" pack-wasm "$run/bash.wasm" --name bash \
  --source "$catalog" --provenance "$run/provenance.json"
