#!/usr/bin/env bash
# Build the opt-in WASI commands outside the app.
set -euo pipefail
unset CDPATH
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
pkg=$(cd "$here/../../rust-pkg" && pwd)
cache=${1:?usage: build.sh SOURCE_CACHE NEW_OUTPUT_DIRECTORY}
out=${2:?missing new output directory}
sdk=${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34}
# grep -Fxq '34' "$sdk/VERSION"
command -v yat2m >/dev/null || { echo "Install yat2m from libgpg-error" >&2; exit 1; }
mkdir -p "$cache"
cache=$(cd "$cache" && pwd)
mkdir "$out"
out=$(cd "$out" && pwd)
export ASHELL_SOURCE=${ASHELL_SOURCE:-"$pkg/../process-overlay"}
[[ $ASHELL_SOURCE == /* ]] || ASHELL_SOURCE="$PWD/$ASHELL_SOURCE"
root=$(mktemp -d "$cache/build.XXXXXXXX")
echo "Build directory: $root"
# Keep the WASI compiler, overlay headers and emulation flags in this shell.
# shellcheck source=../../rust-pkg/wasi-env.sh
source "$pkg/wasi-env.sh" "$root"
cd "$root"
mkdir include prefix
pin=$(<"$pkg/process-overlay-version")
while read -r sha name; do
    if [[ ! -f $cache/$name ]]; then
        curl -fsSL --retry 2 "https://gnupg.org/ftp/gcrypt/${name%-*}/$name" -o "$name"
        echo "$sha  $name" | shasum -a 256 -c -
        mv "$name" "$cache/$name"
    fi
    echo "$sha  $cache/$name" | shasum -a 256 -c -
    tar -xjf "$cache/$name"
done < "$here/checksums"
patch -d libassuan-3.0.2 -p1 < "$here/libassuan.patch"
patch -d gnupg-2.5.24 -p1 < "$here/gnupg.patch"
# Use the release header for the single-threaded pipe server.
sed -e 's/@NPTH_CONFIG_HOST@/wasm32-wasi/' -e 's/@PACKAGE_VERSION@/1.8/' -e 's/@VERSION_NUMBER@/0x010800/' -e 's/@INSERT_SYS_TIME_H@/include <sys\/time.h>/' -e 's/@INSERT_TIME_H@/include <time.h>/' -e 's/@INSERT_SYS_SELECT_H@/include <sys\/select.h>/' -e 's/@INSERT_SIGNAL_H@/include <signal.h>/' -e 's/@INSERT_EXPOSE_RWLOCK_API@/0/' -e 's/_npth_socklen_t/socklen_t/g' -e '/@/d' npth-1.8/src/npth.h.in > include/npth.h
export PATH="$WASI_SDK_PATH/bin:$root/prefix/bin:$PATH"
export CC_FOR_BUILD=/usr/bin/cc
export CC=$sdk/bin/clang
export CPPFLAGS="-I$root/include -I$here/include $CPPFLAGS -I$root/prefix/include --target=wasm32-wasip1 -isysroot $WASI_SDK_PATH/share/wasi-sysroot"
export CFLAGS="-O2 -ffile-prefix-map=$root=. -Wno-error=implicit-function-declaration -Wno-error=incompatible-function-pointer-types -Wno-error=int-conversion -fno-strict-aliasing"
export LDFLAGS="-L$root/prefix/lib"
export PKG_CONFIG_LIBDIR="$root/prefix/lib/pkgconfig" PKG_CONFIG_PATH=
export GPGRT_CONFIG="$root/prefix/bin/gpgrt-config"
configure() (
    local prefix="$root/prefix"
    if [[ $1 == gnupg-* ]]; then prefix=/usr; fi
    cd "$1"
    shift
    ./configure --build=aarch64-apple-darwin --host="$ASHELL_WASI_HOST" --prefix="$prefix" --sysconfdir=/etc "$@"
)
configure libgpg-error-1.61 --disable-shared --disable-nls --disable-threads --disable-tests
make -C libgpg-error-1.61/src -f Makefile -f "$here/objects.mk" generated
make -C libgpg-error-1.61/src -j4 install-libLTLIBRARIES install-binSCRIPTS install-data
configure libassuan-3.0.2 --disable-shared --enable-static
configure libksba-1.9.1 --disable-shared --enable-static
configure libgcrypt-1.12.4 --disable-shared --enable-static --disable-asm --disable-doc --enable-random=getentropy --disable-padlock-support --disable-aesni-support --disable-avx-support
for part in compat mpi cipher random; do
    make -C "libgcrypt-1.12.4/$part" -j4
done
for lib in libgcrypt-1.12.4 libassuan-3.0.2 libksba-1.9.1; do
    make -C "$lib/src" -f Makefile -f "$here/objects.mk" generated
    make -C "$lib/src" -j4 install-libLTLIBRARIES install-nodist_includeHEADERS install-pkgconfigDATA
done
# The final link supplies these functions through the a-Shell overlay.
export ac_cv_func_fork=yes ac_cv_func_sigprocmask=yes ac_cv_func_waitpid=yes
configure gnupg-2.5.24 --disable-nls --disable-tests --disable-doc --disable-dirmngr --disable-gpgsm --disable-ldap --disable-gnutls --disable-ntbtls --disable-keyboxd --disable-scdaemon --disable-tpm2d --disable-bzip2 --disable-zip --disable-sqlite --disable-tofu
src=gnupg-2.5.24
# Use the host formatter, even when cross-compiling without the full manual.
make -C "$src/doc" YAT2M="$(command -v yat2m)" gpg.1 gpg-agent.1
mkdir -p "$out/man/man1"
for page in gpg.1 gpg-agent.1; do
    test -s "$src/doc/$page"
    # Keep roff's escaped spaces without trailing whitespace in the catalog.
    sed -E 's/[[:blank:]]+$/&\\\&/' "$src/doc/$page" > "$out/man/man1/$page"
done
make -C "$src/common" -f Makefile -f "$here/objects.mk" generated
make -C "$src/common" -j4 libcommon.a libgpgrl.a
make -C "$src/kbx" -j4 libkeybox.a
make -C "$src/regexp" -j4
read -r -a shim_flags <<< "$CPPFLAGS $CFLAGS"
"$CC" "${shim_flags[@]}" -c "$here/shim.c" -o shim.o
for tool in agent g10; do
    cmd=gpg
    if [[ $tool == agent ]]; then cmd=gpg-agent; fi
    # Link the actual command objects so the CRT cannot select a weak main.
    make -C "$src/$tool" -j4 -f Makefile -f "$here/objects.mk" wasm.a
    mkdir "$tool"
    (cd "$tool" && "$AR" x "../$src/$tool/wasm.a")
    bash "$pkg/build-fork.sh" "$out/$cmd.wasm" shim.o "$tool"/*.o \
        "$src"/{kbx/libkeybox,common/libcommon,common/libgpgrl,regexp/libregexp}.a \
        prefix/lib/{libksba,libassuan,libgcrypt,libgpg-error}.a wasm-process/tty.c
    chmod +x "$out/$cmd.wasm"
    wasm-tools validate "$out/$cmd.wasm"
    wasm-tools print "$out/$cmd.wasm" | awk '/^  \(import / {print $2, $3}' > "$tool.imports"
    grep -Fq '"ashell_v1" "process_fork"' "$tool.imports"
    grep -Fq '"ashell_v1" "process_exec_at"' "$tool.imports"
    if grep -F '"sock_' "$tool.imports" || grep -aFq "$root" "$out/$cmd.wasm"; then
        echo "Unexpected socket import or local build path in $cmd" >&2
        exit 1
    fi
done
# Pinentry is a leaf process. It needs the terminal overlay, but does not
# fork, so there is no continuation for Asyncify or the fork indexer.
src=pinentry-1.3.3
patch -d "$src" -p1 < "$here/pinentry.patch"
configure "$src" --enable-pinentry-tty --disable-pinentry-curses --disable-fallback-curses \
    --disable-pinentry-emacs --disable-inside-emacs --disable-pinentry-gtk2 \
    --disable-pinentry-gnome3 --disable-pinentry-qt --disable-pinentry-qt5 \
    --disable-pinentry-qt4 --disable-pinentry-tqt --disable-pinentry-efl --disable-pinentry-fltk
make -C "$src/secmem" libsecmem.a
make -C "$src/pinentry" libpinentry.a
make -C "$src/tty" pinentry-tty.o
# libassuan's system hook table references fork until wasm-opt removes the
# unused client code. Resolve it at link time and verify it is gone below.
bash "$pkg/build-fork.sh" --spawn pinentry-linked.wasm shim.o \
    "$src/tty/pinentry-tty.o" "$src/pinentry/libpinentry.a" "$src/secmem/libsecmem.a" \
    prefix/lib/{libassuan,libgpg-error}.a wasm-process/{tty,fork}.c
"${WASM_OPT:-wasm-opt}" -O2 pinentry-linked.wasm -o "$out/pinentry-tty.wasm"
chmod +x "$out/pinentry-tty.wasm"
wasm-tools validate "$out/pinentry-tty.wasm"
wasm-tools print "$out/pinentry-tty.wasm" | awk '/^  \(import / {print $2, $3}' > pinentry.imports
grep -Fq '"ashell_v1" "process_tty"' pinentry.imports
if grep -E '"sock_|"process_fork"' pinentry.imports || grep -aFq "$root" "$out/pinentry-tty.wasm"; then
    echo "Unexpected fork, socket import or local build path in pinentry-tty" >&2
    exit 1
fi

# Ship the matching source and notices alongside the package recipes.
sources="$out/sources"
mkdir -p "$sources/ports/gpg/include/sys" "$sources/rust-pkg/fork-profile/src"
while read -r sha name; do
    cp "$cache/$name" "$sources/"
    src=${name%.tar.bz2}
    mkdir "$sources/$src"
    cp "$src"/COPYING* "$sources/$src/"
done < "$here/checksums"
(cd "$sources" && shasum -c -a 256 "$here/checksums")
cp "$here"/{README.md,build.sh,checksums,gnupg.patch,libassuan.patch,pinentry.patch,objects.mk,shim.c,test.sh,test-homedir.sh,test-pinentry.sh,test-interactive.sh,test-manual.sh,test-man-pages.sh} "$sources/ports/gpg/"
cp "$here/include/"{__struct_sockaddr_un.h,pinentry-input.h} "$sources/ports/gpg/include/"
cp "$here/include/sys/socket.h" "$sources/ports/gpg/include/sys/"
cp "$pkg"/{README.md,build.py,build-fork.sh,wasi-env.sh,permissions.c,root.c,process-overlay-version,rust-toolchain-version} "$sources/rust-pkg/"
cp "$pkg/fork-profile"/{Cargo.toml,Cargo.lock,LICENSE} "$sources/rust-pkg/fork-profile/"
cp "$pkg/fork-profile/src/main.rs" "$sources/rust-pkg/fork-profile/src/"
git -c tar.umask=0002 -C "$ASHELL_SOURCE" archive "$pin" LICENSE wasm-process | tar -xf - -C "$sources"
jq -n --arg overlay "$pin" --arg overlay_url "https://github.com/holzschu/a-shell/tree/$pin/wasm-process" \
    '{source:"GnuPG",version:"2.5.24",sources:"sources/",overlay_commit:$overlay,overlay_url:$overlay_url,wasi_sdk:34,binaryen:133}' \
    > "$sources/provenance.json"
jq '.source = "Pinentry" | .version = "1.3.3"' "$sources/provenance.json" > "$sources/pinentry.json"
uv run "$pkg/build.py" pack-wasm "$out/pinentry-tty.wasm" --name pinentry-tty \
    --source "$out" --provenance "$sources/pinentry.json"
uv run "$pkg/build.py" pack-wasm "$out/gpg-agent.wasm" --name gpg-agent \
    --source "$out" --provenance "$sources/provenance.json"

# The interactive client and its two helpers must come from the same build.
# Keep the manual copy and the pkg payload in the same layout.
mkdir -p "$out/share/gpg"
cp "$out/gpg-agent.wasm" "$out/pinentry-tty.wasm" "$out/share/gpg/"
printf '%s\n' '#!/bin/sh' 'exec wasmkit "$HOME/Documents/bin/gpg.wasm3" "$@"' > gpg-launcher
uv run "$pkg/build.py" pack-wasm "$out/gpg.wasm" --name gpg \
    --data-tree "$out/share/gpg" --launcher "$root/gpg-launcher" \
    --source "$out" --provenance "$sources/provenance.json"
