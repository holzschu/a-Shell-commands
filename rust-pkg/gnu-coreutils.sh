#!/usr/bin/env bash
# Build unmodified upstream C sources; keep the GPL executables in the private pkg catalog.
set -euo pipefail
unset CDPATH
if [ "$#" != 4 ]; then
  printf 'Usage: %s CATALOG WORK_DIRECTORY APP_OVERLAY_DIRECTORY APP_OVERLAY_COMMIT\n' "$0" >&2
  exit 2
fi
catalog=$1
work=$2
# Never package an up-to-date target left by a different link recipe.
if [[ -e "$work" || -L "$work" ]]; then
  echo "GNU work directory already exists: $work" >&2
  exit 1
fi
overlay=$3
overlay_commit=$4
sdk=${WASI_SDK_PATH:?set WASI_SDK_PATH to pinned WASI SDK 34}
wasm_opt=${WASM_OPT:?set WASM_OPT to pinned Binaryen 133}
version=9.12
source_digest=a480198559733e9b3da999e90543ac6f888a2caa544d8d664c5a1f17e528e210
source_url="https://ftp.gnu.org/gnu/coreutils/coreutils-$version.tar.xz"
recipe_dir=$(cd "$(dirname "$0")" && pwd)
builder="$recipe_dir/build.py"
case "$overlay_commit" in
  *[!0-9a-f]*) exit 2 ;;
esac
test "${#overlay_commit}" = 40
test "$overlay_commit" = "$(<"$recipe_dir/process-overlay-version")"
overlay_repo=$(git -C "$overlay" rev-parse --show-toplevel)
case "$work:$catalog:$overlay:$sdk:$wasm_opt:$recipe_dir" in *' '*) printf 'Use absolute working paths without spaces\n' >&2; exit 2 ;; esac
for path in "$work" "$catalog" "$overlay" "$sdk" "$wasm_opt"; do test "${path:0:1}" = /; done
"$wasm_opt" --version | grep -Eq '^wasm-opt version 133([[:space:]]|$)'
mkdir -p "$(dirname "$work")"
mkdir "$work"
# Configure and link against the same committed headers and implementation.
git -C "$overlay_repo" archive "$overlay_commit" wasm-process | tar -xf - -C "$work"
overlay="$work/wasm-process"
exec 3>&1 >"$work/build.log" 2>&1
trap 'tail -n 80 "$work/build.log" >&3' EXIT
archive="$work/coreutils-$version.tar.xz"
curl --fail --silent --show-error --location --retry 3 "$source_url" -o "$archive"
printf '%s  %s\n' "$source_digest" "$archive" | sha256sum -c -
source="$work/coreutils-$version"
tar -xJf "$archive" -C "$work"
export LC_ALL=C SOURCE_DATE_EPOCH=0
cc=("$sdk/bin/clang" --target=wasm32-unknown-wasip1 "--sysroot=$sdk/share/wasi-sysroot")
cppflags=("-I$overlay/include" -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID
  -D_WASI_EMULATED_MMAN -D_WASI_EMULATED_PROCESS_CLOCKS)
# The overlay exposes getrlimit to Gnulib's sort; link its implementation too.
for stem in process signals fork accounts resources; do
  "${cc[@]}" -O2 -std=c17 -Wall -Wextra -Werror -D_DEFAULT_SOURCE "${cppflags[@]}" \
    -c "$overlay/$stem.c" -o "$work/$stem.o"
done
"$sdk/bin/llvm-ar" rcs "$work/libashell-process.a" "$work/"{process,signals,fork,accounts,resources}.o

# Configure probes the archive used by ls, sort and env. The timeout link
# builds the same pinned sources with executable-image support below.
# Never assert that plain fork works; this overlay supports a pre-exec continuation only.
cd "$work"
mkdir -p build
cd "$work/build"
# Gnulib's native runtime probe accepts ENOEXEC or an admitted worker's exit 127
# for a file without a shebang. Both a-Shell engines produce the latter.
gl_cv_func_posix_spawnp_secure_exec=yes \
  CC="${cc[*]}" AR="$sdk/bin/llvm-ar" RANLIB="$sdk/bin/llvm-ranlib" CPPFLAGS="${cppflags[*]}" \
  CFLAGS="-O2 -g0 -ffile-prefix-map=$work=/build" \
  LDFLAGS="-Wl,--export-if-defined=__stack_pointer" \
  LIBS="$work/libashell-process.a -lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-mman -lwasi-emulated-process-clocks -lsetjmp" \
  "$source/configure" --host=wasm32-unknown-wasi --build="$("$source/build-aux/config.guess")" \
  --disable-nls --disable-threads --disable-acl --disable-xattr --disable-libcap --without-selinux \
  --without-libgmp
# Finish Automake's generated sources before compiling the compatibility TU
# or any named utility target. A named make target does not do this itself.
make -j2 -f Makefile -f - ashell-built-sources <<'MAKE'
.PHONY: ashell-built-sources
ashell-built-sources: $(BUILT_SOURCES)
MAKE
for header in dirent.h langinfo.h locale.h signal.h spawn.h sys/wait.h unistd.h; do
  if ! test -s "lib/$header"; then
    printf 'Missing generated Gnulib header before selective build: %s\n' "$header" >&2
    exit 1
  fi
done
"${cc[@]}" -O2 -std=c17 -Wall -Wextra -Werror "${cppflags[@]}" -I "$PWD/lib" -I "$source/lib" \
  -c "$recipe_dir/gnulib-wasi.c" -o "$work/gnulib-wasi.o"
# Only archive members outside the four targets' link closure are omitted.
# Keep compiling independent objects after failures to collect CI diagnostics.
ASHELL_SOURCE="$overlay_repo" CARGO_TARGET_DIR="$work/fork-profile-target" \
  make -k -j2 -f - -f Makefile ASHELL_FORK_BUILD="$recipe_dir/build-fork.sh" \
  ASHELL_GNULIB_HEADER="$recipe_dir/gnulib-wasi.h" \
  ASHELL_GNULIB_OBJECT="$work/gnulib-wasi.o" src/ls src/sort src/env src/timeout <<'MAKE'
ashell_unused = mountlist savedir unlinkdir getaddrinfo getgroups getugroups
ashell_replaced = getdtablesize getlocalename_l-unsafe
override lib_libcoreutils_a_OBJECTS = $(filter-out $(addprefix lib/libcoreutils_a-,$(addsuffix .$(OBJEXT),$(ashell_unused) $(ashell_replaced))),$(am_lib_libcoreutils_a_OBJECTS)) $(ASHELL_GNULIB_OBJECT)
lib/libcoreutils_a-opendirat.o lib/libcoreutils_a-fts.o lib/libcoreutils_a-backupfile.o: CPPFLAGS += -DASHELL_GNULIB_OPENDIRAT -include $(ASHELL_GNULIB_HEADER)
lib/libcoreutils_a-time_rz.o lib/libcoreutils_a-mktime.o: CPPFLAGS += -include $(ASHELL_GNULIB_HEADER)
src/ls.o: CFLAGS += -mllvm -wasm-enable-sjlj
# Keep Automake's object and archive list. Only timeout forks.
src/timeout: private LINK = bash "$(ASHELL_FORK_BUILD)" "$@"
src/timeout: private LIBS =
MAKE

sources="$catalog/sources"
mkdir -p "$sources"
cp "$archive" "$sources/"
cp "$source/COPYING" "$sources/COPYING.coreutils"
cp "$recipe_dir/gnu-coreutils.sh" "$recipe_dir/build-fork.sh" "$recipe_dir/permissions.c" "$recipe_dir/gnulib-wasi.h" "$recipe_dir/gnulib-wasi.c" \
  "$recipe_dir/rust-toolchain-version" "$recipe_dir/process-overlay-version" "$sources/"
mkdir -p "$sources/fork-profile/src"
cp "$recipe_dir/fork-profile/"{Cargo.toml,Cargo.lock} "$sources/fork-profile/"
cp "$recipe_dir/fork-profile/src/main.rs" "$sources/fork-profile/src/"
git -C "$overlay_repo" archive --format=tar "$overlay_commit" LICENSE wasm-process > "$sources/ashell-overlay.tar"

jq -n --arg version "$version" --arg source_url "$source_url" --arg archive_sha256 "$source_digest" \
  --arg overlay_commit "$overlay_commit" --arg overlay_url "https://github.com/demrom/a-shell/tree/$overlay_commit/wasm-process" \
  '{source:"GNU coreutils",version:$version,source_url:$source_url,archive_sha256:$archive_sha256,overlay_commit:$overlay_commit,overlay_url:$overlay_url,wasi_sdk:34,binaryen:133}' \
  > "$work/provenance.json"
for command in ls sort env timeout; do
  payload="$work/$command.wasm"
  case "$command" in
    timeout) payload=src/timeout ;;
    ls) "$wasm_opt" src/ls -O2 --emit-exnref -o "$payload" ;; # SDK setjmp emits legacy Wasm exceptions.
    *) "$wasm_opt" "src/$command" -O2 -o "$payload" ;;
  esac
  uv run "$builder" pack-wasm "$payload" --name "gnu-$command" \
    --source "$catalog" --provenance "$work/provenance.json"
done
