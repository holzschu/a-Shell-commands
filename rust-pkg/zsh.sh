#!/usr/bin/env bash
# Build a private pkg catalog from pristine Zsh and ncurses release archives.
set -euo pipefail
if [[ $# != 4 ]]; then
  printf 'Usage: %s CATALOG WORK_DIRECTORY APP_OVERLAY_DIRECTORY APP_OVERLAY_COMMIT\n' "$0" >&2
  exit 2
fi
catalog=$1
work=$2
overlay=$3
overlay_commit=$4
sdk=${WASI_SDK_PATH:?set WASI_SDK_PATH to pinned WASI SDK 34}
wasm_opt=${WASM_OPT:?set WASM_OPT to pinned Binaryen 133}
recipe=$(cd "$(dirname "$0")" && pwd)
rust_toolchain=$(<"$recipe/rust-toolchain-version")
for path in "$catalog" "$work" "$overlay" "$sdk" "$wasm_opt" "$recipe"; do
  [[ $path = /* && $path != *[[:space:]]* ]] || { echo 'Use absolute working paths without whitespace' >&2; exit 2; }
done
[[ $overlay_commit =~ ^[a-f0-9]{40}$ ]]
[[ $overlay_commit == "$(git -C "$overlay" rev-parse HEAD)" ]]
"$wasm_opt" --version | grep -Eq '^wasm-opt version 133([[:space:]]|$)'

zsh_version=5.9.2
zsh_url="https://www.zsh.org/pub/zsh-$zsh_version.tar.xz"
zsh_sha=36fa734374b44783582cec09bcd67822e2f992c779ec1624ab5596df078d2f81
ncurses_version=6.6
ncurses_url="https://invisible-mirror.net/archives/ncurses/ncurses-$ncurses_version.tar.gz"
ncurses_sha=355b4cbbed880b0381a04c46617b7656e362585d52e9cf84a67e2009b749ff11
mkdir -p "$work"
work=$(mktemp -d "$work/zsh-build.XXXXXXXX")
export LC_ALL=C SOURCE_DATE_EPOCH=0
zsh_archive="$work/zsh-$zsh_version.tar.xz"
ncurses_archive="$work/ncurses-$ncurses_version.tar.gz"
curl --fail --silent --show-error --location --retry 3 "$zsh_url" -o "$zsh_archive"
curl --fail --silent --show-error --location --retry 3 "$ncurses_url" -o "$ncurses_archive"
printf '%s  %s\n' "$zsh_sha" "$zsh_archive" "$ncurses_sha" "$ncurses_archive" | shasum -a 256 -c -
tar -xf "$zsh_archive" -C "$work"
tar -xf "$ncurses_archive" -C "$work"
source="$work/zsh-$zsh_version"
term_source="$work/ncurses-$ncurses_version"

cc=("$sdk/bin/clang" --target=wasm32-unknown-wasip1)
export AR="$sdk/bin/llvm-ar" RANLIB="$sdk/bin/llvm-ranlib"
flags=("-I$overlay/include" -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_PROCESS_CLOCKS -D_WASI_EMULATED_MMAN)
objects=()
for unit in accounts cwd fd-flags fork identity mktemp open-null process resources signals tty; do
  object="$work/$unit.o"
  "${cc[@]}" -O2 -std=c17 "${flags[@]}" -D_DEFAULT_SOURCE -DASHELL_WASI_IMAGE_EXEC -DASHELL_WASI_IMAGE_SPAWN \
    -c "$overlay/$unit.c" -o "$object"
  objects+=("$object")
done
"$AR" rcs "$work/libashell-process.a" "${objects[@]}"
export CC="${cc[*]}" CPPFLAGS="${flags[*]}" CFLAGS="-O2 -g0 -ffile-prefix-map=$work=/build"
# The interactive terminfo lookup can nest two 32 KiB buffers plus other
# frames. With wasm-ld's 64 KiB default, its next libc path lookup traps.
export LDFLAGS='-Wl,-z,stack-size=262144,--wrap=chdir,--wrap=fcntl,--wrap=open,--wrap=__wasilibc_find_relpath,--wrap=__wasilibc_find_relpath_alloc'
export LIBS="$work/libashell-process.a -lwasi-emulated-getpid -lwasi-emulated-signal -lwasi-emulated-process-clocks -lwasi-emulated-mman"

mkdir -p "$work/terminal" "$work/shell"
cd "$work/terminal"
"$term_source/configure" --host=wasm32-unknown-wasi --build="$(sh "$term_source/config.guess")" \
  --with-normal --without-shared --without-debug \
  --without-ada --without-cxx --without-cxx-binding --without-manpages --without-progs --without-tests \
  --with-termlib --disable-db-install --with-fallbacks=vt100,xterm,xterm-256color > configure.out 2>&1 || { tail -80 configure.out >&2; exit 1; }
make -k -j2 libs > make.log 2>&1 || { grep -E 'error:|Error' make.log >&2; exit 1; }

cd "$work/shell"
# WASI's getrusage links but lacks ru_maxrss, which Zsh needs for this path.
# Select Zsh's existing times(2) fallback rather than advertising partial rusage.
ac_cv_func_getrusage=no CPPFLAGS="$CPPFLAGS -I$work/terminal/include" CFLAGS="$CFLAGS -mllvm -wasm-enable-sjlj -mllvm -wasm-use-legacy-eh=true" \
  LDFLAGS="$LDFLAGS -Wl,--export-if-defined=__stack_pointer -L$work/terminal/lib" LIBS="$LIBS -lsetjmp" \
  "$source/configure" --host=wasm32-unknown-wasi --build="$(sh "$source/config.guess")" \
    --disable-dynamic --disable-gdbm --disable-pcre --with-term-lib='tinfow ncursesw' > configure.out 2>&1 || { tail -80 configure.out >&2; exit 1; }
# Zsh's signames generator invokes CPP directly without CPPFLAGS.
make -k -j2 CPP="$CC -E ${flags[*]}" > make.log 2>&1 || { grep -E 'error:|Error|undefined symbol' make.log >&2; exit 1; }

# ZLE registers invalidate_list(void) as a Hookfn taking two arguments.
# Normalize C function-pointer casts before Asyncify without patching Zsh.
# Binaryen 133 cannot Asyncify try_table. Convert legacy EH only afterward.
"$wasm_opt" Src/zsh -O2 --fpcast-emu --asyncify --pass-arg=asyncify-imports@ashell_v1.process_fork \
  --emit-exnref -o "$work/zsh.asyncified.wasm"
CARGO_TARGET_DIR="$work/fork-profile-target" rustup run "$rust_toolchain" cargo run --locked --release \
  --manifest-path "$recipe/fork-profile/Cargo.toml" -- --numeric-eh "$work/zsh.asyncified.wasm" "$work/zsh.wasm"

# Retain notices and recipe, not upstream completion or shell function files.
mkdir -p "$catalog/sources"
cp "$source/LICENCE" "$catalog/sources/LICENCE.zsh"
cp "$term_source/COPYING" "$catalog/sources/COPYING.ncurses"
cp "$(git -C "$overlay" rev-parse --show-toplevel)/LICENSE" "$catalog/sources/LICENSE.ashell"
cp "$recipe/zsh.sh" "$catalog/sources/"
jq -n --arg version "$zsh_version" --arg url "$zsh_url" --arg sha "$zsh_sha" \
  --arg nversion "$ncurses_version" --arg nurl "$ncurses_url" --arg nsha "$ncurses_sha" --arg overlay "$overlay_commit" \
  '{source:"Zsh",version:$version,source_url:$url,archive_sha256:$sha,overlay_commit:$overlay,wasi_sdk:34,binaryen:133,
    ncurses:{version:$nversion,source_url:$nurl,archive_sha256:$nsha}}' > "$work/provenance.json"
uv run "$recipe/build.py" pack-wasm "$work/zsh.wasm" --name zsh --source "$catalog" --provenance "$work/provenance.json"
