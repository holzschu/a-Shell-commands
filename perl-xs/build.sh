#!/bin/bash
# Build the command in a fresh directory on Apple Silicon.
set -euo pipefail
unset CDPATH
src=$(cd "$(dirname "$0")" && pwd)
out=${1:?pass a new absolute directory}
cache=${2:-}
[[ $out = /* && $out != *[!a-zA-Z0-9_./-]* ]] || exit 2
phase='setup'
log=
report_failure() {
    local status=$1
    if (( status != 0 )); then
        printf 'Perl build failed during %s (exit %s).\n' "$phase" "$status" >&2
        if [[ -n $log && -r $log ]]; then
            printf 'Last 25 lines of %s:\n' "$log" >&2
            tail -n 25 "$log" >&2 || true
        fi
    fi
}
trap 'report_failure "$?"' EXIT

# Configure selects the native tools. The WASI recipe supplies its own tools and flags.
unset CC CXX CPP AR LD NM RANLIB CFLAGS CXXFLAGS CPPFLAGS LDFLAGS LIBS
mkdir "$out"
export TMPDIR=$out WASI_PERL_JOBS=2
if ! command -v sha256sum >/dev/null; then
    export PATH="/opt/homebrew/opt/coreutils/libexec/gnubin:$PATH"
fi
if ! command -v sha256sum >/dev/null; then
    printf 'sha256sum is required. Install Homebrew coreutils if macOS does not provide it.\n' >&2
    exit 1
fi

fetch() {
    local file=$1 hash=$2 url=$3
    if [[ -n $cache && -f $cache/$file ]]; then
        cp "$cache/$file" "$out/$file"
    else
        curl --fail --location --silent --show-error --retry 2 "$url" -o "$out/$file"
    fi
    echo "$hash  $out/$file" | sha256sum -c -
}

sdk=$(cd "${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34}" && pwd -P)
if ! grep -Fxq 34.0 "$sdk/VERSION"; then
    printf 'Expected WASI SDK 34.0 in %s. Check WASI_SDK_PATH.\n' "$sdk" >&2
    exit 1
fi
wheel=wasi_perl-0.1.0-py3-none-any.whl
fetch source.tgz 47e4e943f55ea12e75bf46fec773e5bcf50fac2837850a99cc5d0666b2f65556 \
    https://codeload.github.com/ClayGendron/wasi-perl/tar.gz/refs/tags/v0.1.0
fetch "$wheel" 3be7a6a7476b12a8823c9030dcfbb6ffe23175fc942f1069c34e8c8aa28a8f0b \
    "https://files.pythonhosted.org/packages/py3/w/wasi-perl/$wheel"

tar -xzf "$out/source.tgz" -C "$out"
root=$out/wasi-perl-0.1.0
# Tie Perl build timestamps to the verified source archive.
SOURCE_DATE_EPOCH=$(/usr/bin/stat -f %m "$root/README.md")
export SOURCE_DATE_EPOCH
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

phase='host Perl build'
# The macOS 27 SDK declares both calls even when the host lacks them.
tar -xf "$root/downloads/perl-5.42.3.tar.xz" -C "$build/native" --strip-components=1
log=$out/host.log
(
    cd "$build/native"
    set -x
    sh Configure -des -Ud_pipe2 -Ud_dup3 -Dprefix="$build/native-install" -Dman1dir=none -Dman3dir=none \
    	-Dcc="clang -isysroot /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk" \
    	-Accflags="-isysroot /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk" \
    	-Aldflags="-isysroot /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    make -j2
    make install
) > "$log" 2>&1
sha256sum "$build/native/miniperl" > "$build/.native.stamp"

phase='process overlay'
echo $phase
log=$out/begin.log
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
    "$sdk/bin/clang" --target=wasm32-wasip1 --sysroot="$sdk/share/wasi-sysroot" \
        -O2 -I"$overlay/include" -D_DEFAULT_SOURCE \
        -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_MMAN \
        -D_WASI_EMULATED_PROCESS_CLOCKS -DASHELL_WASI_IMAGE_EXEC -DASHELL_WASI_IMAGE_SPAWN \
        -Ddup=__wrap_dup -Ddup2=__wrap_dup2 -c "$overlay"/{process,fork,cwd,fd-flags}.c
)
mkdir -p "$root/recipes/patches/perl-5.42.3"
cp "$src/one-liner.patch" "$root/recipes/patches/perl-5.42.3/"
# Stop after the command. The unrelated snapshot reactor requires SDK 34.
sed '/^# The reactor.s entry/,$d' "$root/scripts/20_target.sh" > "$root/scripts/command.sh"
sed  -i '' 's/sha256sum -c --status/sha256sum -c -/' "$root/scripts/command.sh"
sed  -i '' 's/sha256sum -c --status/sha256sum -c -/g' "$root/scripts/lib.sh"
phase='WASI Perl build'
echo $phase
log=$build/logs/20_target.log
bash "$root/scripts/command.sh"
echo after scripts/command.sh
phase='WASI Perl link'
echo $phase
log=$out/link.log
bash "$src/link.sh" "$out" > "$log" 2>&1

phase='XS and package preparation'
echo $phase
log=
unzip -qj "$out/$wheel" wasi_perl/artifacts/Artistic wasi_perl/artifacts/Copying \
    wasi_perl-0.1.0.dist-info/licenses/LICENSE -d "$out/licenses"
# The process overlay and the bundled compression code carry separate notices.
git -C "$app" show "${pin}:LICENSE" > "$out/licenses/a-Shell"
cp "$build/target/cpan/Compress-Raw-Bzip2/bzip2-src/LICENSE" "$out/licenses/bzip2"
cp "$build/target/cpan/Compress-Raw-Zlib/zlib-src/zlib.h" "$out/licenses/zlib.h"
cp "$src/tests/fork.pl" "$src/tests/exec.pl" "$out/"
# Install the two CPAN distributions separately. The wheel already contains
# their Perl files. Keep those out of the interpreter archive as well.
mkdir -p "$out/addons/"{Text,Cpanel/JSON,licenses} "$out/csv" "$out/json"
mv "$out/lib/wasm32-wasi/Text/CSV_XS.pm" "$out/addons/Text/"
mv "$out/lib/wasm32-wasi/Cpanel/JSON/XS" "$out/lib/wasm32-wasi/Cpanel/JSON/XS.pm" "$out/addons/Cpanel/JSON/"
tar -xf "$root/downloads/Text-CSV_XS-1.65.tgz" -C "$out/csv" --strip-components=1
tar -xf "$root/downloads/Cpanel-JSON-XS-4.83.tar.gz" -C "$out/json" --strip-components=1
cmp "$out/csv/CSV_XS.pm" "$out/addons/Text/CSV_XS.pm"
cmp "$out/json/XS.pm" "$out/addons/Cpanel/JSON/XS.pm"
cp "$out/licenses/Artistic" "$out/licenses/Copying" "$out/json/utf8_range.h" "$out/addons/licenses/"
cp "$out/csv/README" "$out/addons/licenses/Text-CSV_XS"
cp "$out/json/COPYING" "$out/addons/licenses/Cpanel-JSON-XS"
phase='XS build'
bash "$src/compile-xs.sh" "$out" Text::CSV_XS 1.65 "$out/csv/CSV_XS.xs"
bash "$src/compile-xs.sh" "$out" Cpanel::JSON::XS 4.83 "$out/json/XS.xs" "$out/json/utf8_range.c"

phase='packaging'
for name in perl-xs addons; do
    files=(perl-xs.wasm lib fork.pl exec.pl licenses)
    if [[ $name == addons ]]; then files=(addons); fi
    COPYFILE_DISABLE=1 tar --format=ustar -czf "$out/$name.tar.gz" -C "$out" "${files[@]}"
done
shasum -a 256 "$out/perl-xs.wasm" "$out/addons/auto/Text/CSV_XS/CSV_XS.wasm" "$out/addons/auto/Cpanel/JSON/XS/XS.wasm"
