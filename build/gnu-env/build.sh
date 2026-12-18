#!/usr/bin/env bash
# Build GNU env for the a-Shell WebView process API on x86-64 Linux.
set -euo pipefail

if [[ $# != 1 || $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
    echo "Usage (x86-64 Linux): $0 OUTPUT_DIRECTORY" >&2
    exit 2
fi
recipe=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
mkdir -p -- "$1"
output=$(cd -- "$1" && pwd -P)
work=$(mktemp -d)
trap 'rm -rf -- "${work:?}"' EXIT
work=$(cd -- "$work" && pwd -P)
if [[ "$work:$recipe" =~ [[:space:]] ]]; then
    echo "The temporary and recipe directories must not contain whitespace" >&2
    exit 2
fi

download() {
    curl --fail --silent --show-error --location --retry 3 "$1" -o "$2"
    printf '%s  %s\n' "$3" "$2" | sha256sum --check
}

cd "$work"
download https://ftp.gnu.org/gnu/coreutils/coreutils-9.12.tar.xz coreutils-9.12.tar.xz \
    a480198559733e9b3da999e90543ac6f888a2caa544d8d664c5a1f17e528e210
download https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-34/wasi-sdk-34.0-x86_64-linux.tar.gz wasi-sdk.tar.gz \
    b761e3a0721dbae9c09a0059e5fdb2bf917d1b4a8a7b430fb3b5aafb0984b2c4
download https://github.com/WebAssembly/binaryen/releases/download/version_133/binaryen-version_133-x86_64-linux.tar.gz binaryen.tar.gz \
    2dc9c7813f5375db93d96ead4b78222fcc3e2677bbb832297af4797782a37489
mkdir sdk binaryen
tar -xJf coreutils-9.12.tar.xz
tar -xzf wasi-sdk.tar.gz --strip-components=1 -C sdk
tar -xzf binaryen.tar.gz --strip-components=1 -C binaryen

overlay_commit=$(<"$recipe/../../rust-pkg/process-overlay-version")
[[ $overlay_commit =~ ^[0-9a-f]{40}$ ]]
overlay_repo=https://github.com/holzschu/a-shell.git
git init -q overlay
git -C overlay remote add origin "$overlay_repo"
git -C overlay fetch --depth=1 --filter=blob:none origin "$overlay_commit"
git -c tar.umask=0002 -C "$work/overlay" archive --format=tar "$overlay_commit" LICENSE wasm-process >"$work/ashell-overlay.tar"
tar -xf "$work/ashell-overlay.tar" -C "$work/overlay"

export LC_ALL=C SOURCE_DATE_EPOCH=0
source="$work/coreutils-9.12"
sdk="$work/sdk"
overlay="$work/overlay/wasm-process"
cc=("$sdk/bin/clang" --target=wasm32-unknown-wasip1 "--sysroot=$sdk/share/wasi-sysroot")
cppflags=("-I$overlay/include" -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID
    -D_WASI_EMULATED_MMAN -D_WASI_EMULATED_PROCESS_CLOCKS)
for stem in process signals fork accounts; do
    "${cc[@]}" -O2 -std=c17 -Wall -Wextra -Werror -I "$overlay/include" \
        -c "$overlay/$stem.c" -o "$work/$stem.o"
done
"$sdk/bin/llvm-ar" rcs "$work/libashell-process.a" "$work/"{process,signals,fork,accounts}.o

mkdir build
cd build
# Gnulib's secure-exec probe accepts the admitted worker's exit 127 for a file without a shebang.
gl_cv_func_posix_spawnp_secure_exec=yes \
    CC="${cc[*]}" AR="$sdk/bin/llvm-ar" RANLIB="$sdk/bin/llvm-ranlib" CPPFLAGS="${cppflags[*]}" \
    CFLAGS="-O2 -g0 -ffile-prefix-map=$work=/build" \
    LDFLAGS="-Wl,--export-if-defined=__stack_pointer" \
    LIBS="$work/libashell-process.a -lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-mman -lwasi-emulated-process-clocks -lsetjmp" \
    "$source/configure" --host=wasm32-unknown-wasi --build="$("$source/build-aux/config.guess")" \
    --disable-nls --disable-threads --disable-acl --disable-xattr --disable-libcap --without-selinux \
    --without-libgmp

# A selective Automake target does not generate Gnulib's headers for us.
make -j2 -f Makefile -f - ashell-built-sources <<'MAKE'
.PHONY: ashell-built-sources
ashell-built-sources: $(BUILT_SOURCES)
MAKE
"${cc[@]}" -O2 -std=c17 -Wall -Wextra -Werror "${cppflags[@]}" -I "$PWD/lib" -I "$source/lib" \
    -c "$recipe/gnulib-wasi.c" -o "$work/gnulib-wasi.o"

# Omit backends outside env's link closure and use the WASI compatibility object.
make -j2 -f - -f Makefile ASHELL_GNULIB_HEADER="$recipe/gnulib-wasi.h" \
    ASHELL_GNULIB_OBJECT="$work/gnulib-wasi.o" src/env <<'MAKE'
ashell_unused = mountlist savedir unlinkdir getaddrinfo getgroups getugroups
ashell_replaced = getdtablesize getlocalename_l-unsafe
override lib_libcoreutils_a_OBJECTS = $(filter-out $(addprefix lib/libcoreutils_a-,$(addsuffix .$(OBJEXT),$(ashell_unused) $(ashell_replaced))),$(am_lib_libcoreutils_a_OBJECTS)) $(ASHELL_GNULIB_OBJECT)
lib/libcoreutils_a-opendirat.o lib/libcoreutils_a-fts.o lib/libcoreutils_a-backupfile.o: CPPFLAGS += -DASHELL_GNULIB_OPENDIRAT -include $(ASHELL_GNULIB_HEADER)
lib/libcoreutils_a-time_rz.o lib/libcoreutils_a-mktime.o: CPPFLAGS += -include $(ASHELL_GNULIB_HEADER)
src/env: private LDFLAGS += -Wl,--wrap=ashell_process_control
MAKE

"$work/binaryen/bin/wasm-opt" src/env -O2 -o "$work/gnu-env.wasm"
printf '{"overlay_commit":"%s","overlay_url":"%s"}\n' \
    "$overlay_commit" "${overlay_repo%.git}/tree/$overlay_commit/wasm-process" > "$work/provenance.json"
tar --format=ustar --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner --mode=0644 -cf - \
    -C "$work" coreutils-9.12.tar.xz ashell-overlay.tar provenance.json \
    -C "$recipe/../.." rust-pkg/process-overlay-version build/gnu-env/{build.sh,gnulib-wasi.c,gnulib-wasi.h} |
    gzip -n > "$work/gnu-env-source.tar.gz"
mv -- "$work/gnu-env.wasm" "$work/gnu-env-source.tar.gz" "$output/"
cd "$output"
sha256sum gnu-env.wasm
