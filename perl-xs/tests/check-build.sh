#!/bin/bash
# Build the host recipe with a real Clang that supplies neither WASI default.
set -euo pipefail
unset CDPATH
here=$(cd "$(dirname "$0")/.." && pwd)
work=${1:?pass a new absolute scratch directory}
cache=${2:?pass the verified input cache directory}
sdk=$(cd "${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34}" && pwd -P)
[[ $work = /* && $work != *[!a-zA-Z0-9_./-]* ]] || exit 2
mkdir "$work"
custom=$work/sdk
mkdir -p "$custom/bin"
ln -s "$sdk/"{VERSION,share} "$custom/"
for tool in llvm-ar llvm-nm llvm-ranlib wasm-ld; do
    ln -s "$sdk/bin/$tool" "$custom/bin/$tool"
done
export PERL_XS_CHECK_CLANG="$sdk/bin/clang"
cat > "$custom/bin/clang" <<'CLANG'
#!/bin/sh
exec "$PERL_XS_CHECK_CLANG" --no-default-config --target=arm64-apple-darwin "$@"
CLANG
chmod +x "$custom/bin/clang"

# Reproduce the WASI compiler and flags exported by the caller of build.sh.
export WASI_SDK_PATH="$custom"
export CPPFLAGS="--target=wasm32-wasip1 -isysroot $WASI_SDK_PATH/share/wasi-sysroot"
export CFLAGS="$CPPFLAGS"
export CC="$WASI_SDK_PATH/bin/clang $CPPFLAGS"
# Expose any compiler settings the recipe leaves in the environment.
export MAKEFLAGS=-e

bash "$here/build.sh" "$work/out" "$cache"
file "$work/out/wasi-perl-0.1.0/build/native-install/bin/perl" | grep -q 'Mach-O.*arm64'
wasm-tools validate "$work/out/perl-xs.wasm"
for module in Text/CSV_XS/CSV_XS Cpanel/JSON/XS/XS; do
    wasm-tools validate --features=legacy-exceptions "$work/out/addons/auto/$module.wasm"
done
# a-Shell's tar warns about extended headers macOS writes by default.
for archive in perl-xs addons; do
    LC_ALL=C /usr/bin/tar -tvvf "$work/out/$archive.tar.gz" 2>&1 | grep -F 'POSIX ustar format'
done
echo 'Perl and both XS modules build with exported WASI flags and a local SDK'
