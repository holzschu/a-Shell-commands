#!/bin/bash
# Build the command in a fresh directory on Apple Silicon.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
out=${1:?pass a new absolute directory}
cache=${2:-}
[[ $out = /* && $out != *[!a-zA-Z0-9_./-]* ]] || exit 2
mkdir "$out"
export TMPDIR=$out WASI_PERL_JOBS=2
export PATH="/opt/homebrew/opt/coreutils/libexec/gnubin:$PATH"
sha256sum --version >/dev/null

fetch() {
    local file=$1 hash=$2 url=$3
    if [[ -n $cache && -f $cache/$file ]]; then
        cp "$cache/$file" "$out/$file"
    else
        curl --fail --location --silent --show-error --retry 2 "$url" -o "$out/$file"
    fi
    echo "$hash  $out/$file" | sha256sum -c -
}

sdk=${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34}
grep -qx 34.0 "$sdk/VERSION"
wheel=wasi_perl-0.1.0-py3-none-any.whl
fetch source.tgz 47e4e943f55ea12e75bf46fec773e5bcf50fac2837850a99cc5d0666b2f65556 \
    https://codeload.github.com/ClayGendron/wasi-perl/tar.gz/refs/tags/v0.1.0
fetch "$wheel" 3be7a6a7476b12a8823c9030dcfbb6ffe23175fc942f1069c34e8c8aa28a8f0b \
    "https://files.pythonhosted.org/packages/py3/w/wasi-perl/$wheel"

tar -xzf "$out/source.tgz" -C "$out"
root=$out/wasi-perl-0.1.0
build=$root/build
mkdir -p "$build/tools" "$build/native"
ln -s "$sdk" "$build/tools/wasi-sdk"
unzip -q "$out/$wheel" 'wasi_perl/artifacts/lib/*' -d "$out"
mv "$out/wasi_perl/artifacts/lib/perl5/5.42" "$out/lib"
while read -r hash file url; do
    case "$file" in
        perl-*.tar.xz|Cpanel-JSON-XS-*|Text-CSV_XS-*)
            fetch "$file" "$hash" "$url"
            mv "$out/$file" "$root/downloads/"
            ;;
    esac
done < "$root/downloads/SHA256SUMS"

# The macOS 27 SDK declares both calls even when the host lacks them.
tar -xf "$root/downloads/perl-5.42.3.tar.xz" -C "$build/native" --strip-components=1
(
    cd "$build/native"
    sh Configure -des -Ud_pipe2 -Ud_dup3 -Dprefix="$build/native-install" -Dman1dir=none -Dman3dir=none
    make -j2
    make install
) > "$out/host.log" 2>&1
sha256sum "$build/native/miniperl" > "$build/.native.stamp"

# GNUmakefile and Makefile must be distinct on case-insensitive APFS.
sed -i '' "s/^WASI_SDK_NAME=.*/WASI_SDK_NAME=wasi-sdk/" "$root/scripts/lib.sh"
patch -d "$root" -p1 < "$src/process.patch"
app=${ASHELL_SOURCE:-"$src/../process-overlay"}
pin=$(<"$src/../rust-pkg/process-overlay-version")
git -C "$app" archive "$pin" wasm-process | tar -xf - -C "$out"
overlay="$out/wasm-process"
cp "$overlay/include/sys/wait.h" "$root/recipes/include/sys/wait.h"
mkdir "$out/objects"
# Perl's libc pulls in dup3 and its dup/dup2 stubs. Redirect those two calls to the overlay.
(
    cd "$out/objects"
    "$sdk/bin/clang" -O2 -I"$overlay/include" -D_DEFAULT_SOURCE \
        -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_MMAN \
        -D_WASI_EMULATED_PROCESS_CLOCKS -DASHELL_WASI_IMAGE_EXEC -DASHELL_WASI_IMAGE_SPAWN \
        -Ddup=__wrap_dup -Ddup2=__wrap_dup2 -c "$overlay"/{process,fork,cwd,fd-flags}.c
)
mkdir -p "$root/recipes/patches/perl-5.42.3"
cp "$src/one-liner.patch" "$root/recipes/patches/perl-5.42.3/"
# Stop after the command. The unrelated snapshot reactor requires SDK 34.
sed '/^# The reactor.s entry/,$d' "$root/scripts/20_target.sh" > "$root/scripts/command.sh"
bash "$root/scripts/command.sh"
bash "$src/link.sh" "$out" > "$out/link.log" 2>&1
mkdir "$out/Local"
cp "$src/tests/"*.pm "$out/Local/"
cp "$src/tests/"*.pl "$out/"
for name in Late Bytes; do
    bash "$src/compile-xs.sh" "$out" "Local::$name" "$src/tests/$name.xs" "$out"
done
unzip -qj "$out/$wheel" wasi_perl/artifacts/Artistic wasi_perl/artifacts/Copying \
    wasi_perl-0.1.0.dist-info/licenses/LICENSE -d "$out/licenses"
tar -czf "$out/perl-xs.tar.gz" -C "$out" perl-xs.wasm lib Local auto run.pl bytes.pl fork.pl licenses
shasum -a 256 "$out/perl-xs.wasm" "$out/perl-xs.tar.gz"
