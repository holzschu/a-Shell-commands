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
if ! read -r sdk_version < "$sdk/VERSION" || [[ $sdk_version != 34.0 ]]; then
  printf 'WASI SDK 34.0 is required (found %s)\n' "${sdk_version:-unknown}" >&2
  exit 2
fi
[[ $overlay_commit =~ ^[a-f0-9]{40}$ ]]
[[ $overlay_commit == "$(git -C "$overlay" rev-parse HEAD)" ]]
overlay_status=$(git -C "$overlay" status --porcelain --untracked-files=all)
if [[ -n $overlay_status ]]; then
  echo 'The process overlay checkout must be clean' >&2
  exit 2
fi
# CI has a second checkout outside rust-pkg; only rust-pkg supplies recipe inputs.
recipe_status=$(git -C "$recipe" status --porcelain --untracked-files=all -- .)
if ! git -C "$recipe" diff --quiet HEAD || [[ -n $recipe_status ]]; then
  echo 'The package recipe checkout must be clean' >&2
  echo recipt_status: $recipe_status
  echo git commands: git -C "$recipe" status --porcelain --untracked-files=all -- .
  echo git -C "$recipe" diff --quiet HEAD 
  exit 2
fi
recipe_commit=$(git -C "$recipe" rev-parse HEAD)
rustc_version=$(rustup run "$rust_toolchain" rustc --version)
"$wasm_opt" --version | grep -Eq '^wasm-opt version 133([[:space:]]|$)'

zsh_version=5.9.2
# zsh.org moves superseded releases from pub/ to pub/old/.
zsh_url="https://www.zsh.org/pub/old/zsh-$zsh_version.tar.xz"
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
patches=("$recipe/patches/zsh-5.9.2-split-tty.patch" "$recipe/patches/zsh-5.9.2-script-interpreter.patch"
  "$recipe/patches/zsh-5.9.2-installed-command.patch" "$recipe/patches/zsh-5.9.2-bookmarks.patch")
for source_patch in "${patches[@]}"; do
  patch -d "$source" -p1 < "$source_patch"
done
cp "$recipe/zsh-bookmarks.zsh" "$source/Src/ashell-bookmarks.zsh"

[[ $overlay_commit == "$(<"$recipe/process-overlay-version")" ]]
export ASHELL_SOURCE
ASHELL_SOURCE=$(git -C "$overlay" rev-parse --show-toplevel)
source "$recipe/wasi-env.sh" "$work" || exit
overlay_source=$ASHELL_WASI_OVERLAY
cc=("$CC" --target=wasm32-wasip1 --sysroot="$WASI_SDK_PATH/share/wasi-sysroot")
flags=("${ashell_wasi_cppflags[@]}")
objects=()
for input in "${ashell_wasi_process_sources[@]}" "${ashell_wasi_fork_sources[@]}" "$overlay_source"/{mktemp,tty,open-null}.c; do
  object="$work/$(basename "$input" .c).o"
  # Preserve Zsh's closed-stdin /dev/null handling around the shared open handler.
  extra=()
  case $input in
    */open-null.c) extra=(-D__real_open=ashell_zsh_metadata_open) ;;
    */permissions.c) extra=(-D__wrap_open=ashell_zsh_metadata_open) ;;
  esac
  "${cc[@]}" -O2 -std=c17 "${flags[@]}" -DASHELL_WASI_IMAGE_EXEC -DASHELL_WASI_IMAGE_SPAWN \
    ${extra[@]+"${extra[@]}"} -c "$input" -o "$object"
  objects+=("$object")
done
"$AR" rcs "$work/libashell-process.a" "${objects[@]}"
export CC="${cc[*]}" CPPFLAGS="${flags[*]}" CFLAGS="-O2 -g0 -ffile-prefix-map=$work=/build"
# The interactive terminfo lookup can nest two 32 KiB buffers plus other
# frames. With wasm-ld's 64 KiB default, its next libc path lookup traps.
export LDFLAGS="-Wl,-z,stack-size=262144 ${ashell_wasi_process_ldflags[*]} ${ashell_wasi_fork_ldflags[*]}"
export LIBS="$work/libashell-process.a $LIBS"

mkdir -p "$work/terminal" "$work/shell"
cd "$work/terminal"
"$term_source/configure" --host="$ASHELL_WASI_HOST" --build="$(sh "$term_source/config.guess")" \
  --with-normal --without-shared --without-debug \
  --without-ada --without-cxx --without-cxx-binding --without-manpages --without-progs --without-tests \
  --with-termlib --disable-db-install --with-fallbacks=vt100,xterm,xterm-256color > configure.out 2>&1 || { tail -80 configure.out >&2; exit 1; }
make -k -j2 libs > make.log 2>&1 || { grep -E 'error:|Error' make.log >&2; exit 1; }

cd "$work/shell"
# WASI's getrusage links but lacks ru_maxrss, which Zsh needs for this path.
# Select Zsh's existing times(2) fallback rather than advertising partial rusage.
ac_cv_func_getrusage=no CPPFLAGS="$CPPFLAGS -I$work/terminal/include" CFLAGS="$CFLAGS -mllvm -wasm-enable-sjlj -mllvm -wasm-use-legacy-eh=true" \
  LDFLAGS="$LDFLAGS -L$work/terminal/lib" LIBS="$LIBS -lsetjmp" \
  "$source/configure" --host="$ASHELL_WASI_HOST" --build="$(sh "$source/config.guess")" \
    --disable-dynamic --disable-gdbm --disable-pcre --with-term-lib='tinfow ncursesw' \
    --enable-fndir=/share/zsh/functions --disable-site-fndir --enable-scriptdir=/share/zsh/scripts > configure.out 2>&1 || { tail -80 configure.out >&2; exit 1; }
# Zsh's signames generator invokes CPP directly without CPPFLAGS.
make -k -j2 CPP="$CC -E ${flags[*]}" > make.log 2>&1 || { grep -E 'error:|Error|undefined symbol' make.log >&2; exit 1; }

# ZLE registers invalidate_list(void) as a Hookfn taking two arguments.
# Normalize C function-pointer casts before Asyncify for the ZLE hooks.
# Binaryen 133 cannot Asyncify try_table. Convert legacy EH only afterward.
"$wasm_opt" Src/zsh -O2 --fpcast-emu --asyncify --pass-arg=asyncify-imports@ashell_v1.process_fork \
  --emit-exnref -o "$work/zsh.asyncified.wasm"
CARGO_TARGET_DIR="$work/fork-profile-target" rustup run "$rust_toolchain" cargo run --locked --release \
  --manifest-path "$recipe/fork-profile/Cargo.toml" -- --numeric-eh "$work/zsh.asyncified.wasm" "$work/zsh.wasm"

# Stage the uncompiled functions and completions selected by upstream's install.
make install.fns DESTDIR="$work/data" > install-fns.log 2>&1 || { tail -80 install-fns.log >&2; exit 1; }
share=$work/data/share/zsh
for function in compinit add-zsh-hook colors is-at-least vcs_info _darcs; do
    test -s "$share/functions/$function"
done
# _darcs is distributed as source, separately from the Zsh binary.
cmp "$source/Completion/Unix/Command/_darcs" "$share/functions/_darcs"
cp "$recipe/GPL-2.0.txt" "$share/GPL-2.0.txt"
printf '%s  %s\n' edaef632cbb643e4e7a221717a6c441a4c1a7c918e6e4d56debc3d8739b233f6 "$share/GPL-2.0.txt" | shasum -a 256 -c -
cp "$source/LICENCE" "$share/LICENCE.zsh"
cp "$term_source/COPYING" "$share/COPYING.ncurses"
mkdir -p "$catalog/sources/patches"
cp "${patches[@]}" "$catalog/sources/patches/"
git -c tar.umask=0002 -C "$ASHELL_SOURCE" archive --format=tar "$overlay_commit" LICENSE wasm-process > "$catalog/sources/ashell-overlay.tar"
tar -xOf "$catalog/sources/ashell-overlay.tar" LICENSE > "$share/LICENSE.ashell"
cp "$share/"{LICENCE.zsh,COPYING.ncurses,LICENSE.ashell,GPL-2.0.txt} "$catalog/sources/"
cp "$recipe/"{zsh.sh,zsh-launcher.sh,zsh-bookmarks.zsh,wasi-env.sh,permissions.c,root.c,process-overlay-version} "$catalog/sources/"
launcher_sha=$(shasum -a 256 "$recipe/zsh-launcher.sh" | awk '{print $1}')
jq -n --arg version "$zsh_version" --arg url "$zsh_url" --arg sha "$zsh_sha" \
  --arg nversion "$ncurses_version" --arg nurl "$ncurses_url" --arg nsha "$ncurses_sha" --arg overlay "$overlay_commit" \
  --arg overlay_url "https://github.com/holzschu/a-shell/tree/$overlay_commit/wasm-process" \
  --arg sdk "$sdk_version" --arg recipe "$recipe_commit" --arg toolchain "$rust_toolchain" \
  --arg rustc "$rustc_version" --arg launcher "$launcher_sha" \
  '{source:"Zsh",version:$version,source_url:$url,archive_sha256:$sha,overlay_commit:$overlay,overlay_url:$overlay_url,wasi_sdk:$sdk,binaryen:133,
    recipe_commit:$recipe,rust_toolchain:$toolchain,rustc:$rustc,launcher_sha256:$launcher,
    ncurses:{version:$nversion,source_url:$nurl,archive_sha256:$nsha}}' > "$work/provenance.json"
uv run "$recipe/build.py" pack-wasm "$work/zsh.wasm" --name zsh --source "$catalog" --provenance "$work/provenance.json" \
  --data-tree "$share" --launcher "$recipe/zsh-launcher.sh"
