#!/bin/bash
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
cache=${1:?absolute build directory}
mkdir -p "$cache"
cache=$(cd "$cache" && pwd)
platform=${2:?use iphoneos or iphonesimulator}
case "$platform" in
    iphoneos) target=arm64-apple-ios26.0 ;;
    iphonesimulator) target=arm64-apple-ios26.0-simulator ;;
    *) exit 2 ;;
esac
root=$(mktemp -d "$cache/$platform.XXXXXX")
echo "Native build in $root"
cd "$root"
sdk=$(xcrun --sdk "$platform" --show-sdk-path)
prefix="$root/prefix"
export CC
CC="$(xcrun --sdk "$platform" -f clang) -target $target -isysroot $sdk"
export CFLAGS="-O2 -fvisibility=hidden -ffunction-sections -fdata-sections"
export CPPFLAGS="-I$prefix/include"
export LDFLAGS="-L$prefix/lib -Wl,-dead_strip"
export CC_FOR_BUILD=/usr/bin/cc
export PATH="$prefix/bin:/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" PKG_CONFIG_PATH=
export GPGRT_CONFIG="$prefix/bin/gpgrt-config"
build() (
    name=$1
    digest=$2
    shift 2
    if [[ ! -f $cache/$name.tar.bz2 ]]; then
        curl -fsSL --retry 2 "https://gnupg.org/ftp/gcrypt/${name%-*}/$name.tar.bz2" -o "$root/$name.tar.bz2.part"
        echo "$digest  $root/$name.tar.bz2.part" | shasum -a 256 -c -
        mv "$root/$name.tar.bz2.part" "$cache/$name.tar.bz2"
    fi
    echo "$digest  $cache/$name.tar.bz2" | shasum -a 256 -c -
    tar xjf "$cache/$name.tar.bz2"
    cd "$name"
    delta="$here/${name%-*}.patch"
    if [[ -f $delta ]]; then patch -p1 < "$delta"; fi
    if [[ $name == gnupg-* ]]; then
        set -- --disable-nls "$@"
    else
        set -- --disable-shared --enable-static "$@"
        if [[ $name == libgpg-error-* ]]; then set -- --disable-nls "$@"; fi
    fi
    ./configure --build=aarch64-apple-darwin25 --host=aarch64-apple-darwin --prefix="$prefix" \
        "$@" > ../"$name".configure 2>&1
    if [[ $name == gnupg-* ]]; then return; fi
    make -j2 > ../"$name".make 2>&1
    make install > ../"$name".install 2>&1
)
build libgpg-error-1.61 7a85413f2bc354f4f8aa832b718af122e48965e9e0eb9012ee659c13c6385c93 --disable-tests
build libassuan-3.0.2 d2931cdad266e633510f9970e1a2f346055e351bb19f9b78912475b8074c36f6
build npth-1.8 8bd24b4f23a3065d6e5b26e98aba9ce783ea4fd781069c1b35d149694e90ca3e
build libksba-1.9.1 9afdd398b4a076735e1e7fd29c7f6e7670b6c382aee2d3a55aa937b283f43e5b
build libgcrypt-1.12.4 d77f68f48879510e79a2f65977ccc68981781ea0923e5bdffac2a193ea3d660e --disable-asm --disable-doc
build gnupg-2.5.24 bf149d01a2b9fcc0e4589b8ae8697d3d5c557ea48ed95a3fa55dd3b1187e6039 --disable-tests --disable-doc --disable-dirmngr --disable-gpgsm --disable-ldap --disable-gnutls --disable-ntbtls --disable-keyboxd --disable-scdaemon --disable-tpm2d

cd gnupg-2.5.24
patch -p1 < "$here/embedded.patch"
echo '#include "embedded-agent.inc"' >> agent/gpg-agent.c
cp "$here/embedded-agent.inc" agent/
# Agent and CLI normally live in different executables.
renames="-Dmain=agent_daemon_main -Dopt=agent_options"
for symbol in agent_clear_passphrase agent_delete_key agent_genkey agent_get_passphrase agent_pkdecrypt agent_pksign; do
    renames="$renames -D$symbol=embedded_$symbol"
done
{
    make -C common -j2 libcommonpth.a libgpgrl.a
    make -C regexp -j2
    make -C kbx -j2 libkeybox.a
    make -C agent -j2 CPPFLAGS="$CPPFLAGS $renames" -f Makefile -f - embedded.a <<'MAKE'
embedded.a: $(gpg_agent_OBJECTS)
	$(AR) rcs $@ $^
MAKE
} > "$root/gpg.make" 2>&1
bash "$here/link-worker.sh" "$root" "$platform"
