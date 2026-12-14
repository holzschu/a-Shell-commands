#!/bin/sh
# Verify the staging and build commands using an existing WASI Perl build.
set -eu
unset CDPATH

here=$(cd "$(dirname "$0")" && pwd -P)
build=$(cd "${1:?pass the existing Perl build directory}" && pwd -P)
mkdir "${2:?pass a new scratch directory}"
scratch=$(cd "$2" && pwd -P)
source=$build/wasi-perl-0.1.0
target=$source/build/target

sh "$here/stage-sdk.sh" "$build" "$scratch/sdk"
# The staged config must not expose the path to the host cross compiler.
if grep -Fq "$build/" "$scratch/sdk/CORE/config.h"; then
    echo "FAIL: SDK contains the host build path" >&2
    exit 1
fi
grep -Fq '#define CPPSTDIN "clang -E"' "$scratch/sdk/CORE/config.h"
grep -Fq '#define CPPRUN "clang -E"' "$scratch/sdk/CORE/config.h"
cmp "$build/licenses/a-Shell" "$scratch/sdk/licenses/a-Shell"
cmp "$target/perl.h" "$scratch/sdk/CORE/perl.h"
cmp "$target/lib/ExtUtils/typemap" "$scratch/sdk/typemap"
cmp "$source/recipes/include/sys/wait.h" "$scratch/sdk/compat/sys/wait.h"
printf '%s\n' 'PASS: staged WASI Perl headers and typemap'

sdk=$source/build/tools/wasi-sdk
CC=${CC:-$sdk/bin/clang}
LD=${LD:-$sdk/bin/wasm-ld}
WASI_SYSROOT=${WASI_SYSROOT:-$sdk/share/wasi-sysroot}
WASI_RESOURCE_DIR=${WASI_RESOURCE_DIR:-$("$CC" -print-resource-dir)}
export CC LD WASI_SYSROOT WASI_RESOURCE_DIR
archive=$source/downloads/Text-CSV_XS-1.65.tgz
install=$scratch/install

# A matching C source or a previous object belongs to the extension author.
mkdir "$scratch/host" "$scratch/cpan"
ln -s "$source" "$scratch/host/wasi-perl-0.1.0"
tar -xzf "$archive" -C "$scratch/cpan" --strip-components=1
printf 'preserve source\n' >"$scratch/cpan/CSV_XS.c"
printf 'preserve object\n' >"$scratch/cpan/CSV_XS.o"
bash "$here/../compile-xs.sh" "$scratch/host" Text::CSV_XS 1.65 "$scratch/cpan/CSV_XS.xs"
grep -Fxq 'preserve source' "$scratch/cpan/CSV_XS.c"
grep -Fxq 'preserve object' "$scratch/cpan/CSV_XS.o"
wasm-tools validate "$scratch/host/addons/auto/Text/CSV_XS/CSV_XS.wasm"
printf '%s\n' 'PASS: compiled a host extension without replacing adjacent C and object files'

sh "$here/build-text-csv-xs.sh" "$scratch/sdk" "$archive" "$install"
tar -xOf "$archive" Text-CSV_XS-1.65/CSV_XS.pm >"$scratch/CSV_XS.pm"
cmp "$scratch/CSV_XS.pm" "$install/lib/Text/CSV_XS.pm"
wasm=$install/lib/auto/Text/CSV_XS/CSV_XS.wasm
file "$wasm"
wasm-tools validate "$wasm"
wasm-tools objdump "$wasm" >"$scratch/sections.txt"
grep -q 'custom "dylink.0"' "$scratch/sections.txt"
wasm-tools print "$wasm" >"$scratch/CSV_XS.wat"
grep -Fq '(export "boot_Text__CSV_XS" (func' "$scratch/CSV_XS.wat"
grep -Fq '(import "env" "memory" (memory' "$scratch/CSV_XS.wat"
grep -Fq '(import "env" "__indirect_function_table" (table' "$scratch/CSV_XS.wat"
printf '%s\n' 'PASS: installed the CPAN Perl file and shared WASM module'

printf '%s\n' 'wrong archive bytes' >"$scratch/wrong.tgz"
if sh "$here/build-text-csv-xs.sh" "$scratch/sdk" "$scratch/wrong.tgz" "$scratch/rejected" >"$scratch/rejected.log" 2>&1; then
    printf '%s\n' 'FAIL: accepted an archive with a different SHA-256' >&2
    exit 1
fi
grep -Fq 'SHA-256 mismatch' "$scratch/rejected.log"
[ ! -e "$scratch/rejected/lib" ]
printf '%s\n' 'PASS: rejected a different archive before installation'

if sh "$here/build-text-csv-xs.sh" "$scratch/sdk" "$archive" "$install" >"$scratch/reuse.log" 2>&1; then
    printf '%s\n' 'FAIL: accepted an existing output directory' >&2
    exit 1
fi
cp "$archive" "$scratch/source archive.tgz"
(
    cd "$scratch"
    sh "$here/build-text-csv-xs.sh" ./sdk './source archive.tgz' ./rebuild
) >"$scratch/rebuild.log" 2>&1
cmp "$wasm" "$scratch/rebuild/lib/auto/Text/CSV_XS/CSV_XS.wasm"
cmp "$install/lib/Text/CSV_XS.pm" "$scratch/rebuild/lib/Text/CSV_XS.pm"
printf '%s\n' 'PASS: refused replacement and reproduced both install files using relative paths'

if [ -n "${WASMKIT_RUNNER:-}" ]; then
    guest=$scratch/guest
    mkdir -p "$guest/pm-only/Text"
    tar -xzf "$build/perl-xs.tar.gz" -C "$guest"
    cp "$install/lib/Text/CSV_XS.pm" "$guest/pm-only/Text/"

    run_guest() {
        PERL5LIB='' PERL5OPT='' "$WASMKIT_RUNNER" "$guest/perl-xs.wasm" \
            "-I$1" "-I$guest/lib" "-I$guest/lib/wasm32-wasi" "$here/smoke-csv.pl"
    }

    if run_guest "$guest/pm-only" >"$scratch/pm-only.log" 2>&1; then
        printf '%s\n' 'FAIL: loaded Text::CSV_XS without the side module' >&2
        exit 1
    fi
    grep -Fq "Can't locate loadable object for module Text::CSV_XS" "$scratch/pm-only.log"
    run_guest "$install/lib" >"$scratch/loaded.out" 2>"$scratch/loaded.log"
    grep -Fx 'PASS: Text::CSV_XS 1.65 loaded and parsed CSV' "$scratch/loaded.out"
fi
