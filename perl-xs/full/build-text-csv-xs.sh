#!/bin/sh
# Build a WASI Text::CSV_XS with the native Perl and LLVM commands in a-Shell Full.
set -eu
unset CDPATH

if [ "$#" -ne 3 ]; then
    printf 'Usage: %s PERL_SDK_DIR TEXT_CSV_XS_ARCHIVE NEW_OUTPUT_DIR\n' "$0" >&2
    exit 2
fi

# In a-Shell's Dash, cd inside a command substitution can change the process cwd.
start=$(pwd -P)
absolute_path() {
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        *) printf '%s/%s\n' "${start%/}" "$1" ;;
    esac
}
perl_sdk=$(absolute_path "$1")
archive=$(absolute_path "$2")
out=$(absolute_path "$3")
sysroot=$(absolute_path "${WASI_SYSROOT:-$HOME/Library/usr}")
resource=$(absolute_path "${WASI_RESOURCE_DIR:-$sysroot/lib/clang/22}")

if [ ! -s "$perl_sdk/CORE/config.h" ] || [ ! -s "$perl_sdk/typemap" ] ||
    [ ! -s "$perl_sdk/compat/wasi-perl-libc.h" ]; then
    printf 'Expected the staged WASI Perl SDK in %s\n' "$perl_sdk" >&2
    exit 1
fi
if [ ! -f "$sysroot/include/wasm32-wasip1/stdio.h" ] || [ ! -f "$resource/include/float.h" ]; then
    printf 'Expected WASI and clang headers. In a-Shell Full, install llvm-22 first.\n' >&2
    exit 1
fi

# The output directory is reserved by mkdir. Publish lib only after both files are built.
mkdir -- "$out"
mkdir "$out/build"
cp -- "$archive" "$out/build/source.tgz"
cd "$out/build"

version=1.65
dist=Text-CSV_XS-$version
perl -MDigest::SHA -e '
    open my $archive, "<:raw", $ARGV[0] or die "$ARGV[0]: $!\n";
    die "Text-CSV_XS-1.65.tgz SHA-256 mismatch\n"
        if Digest::SHA->new(256)->addfile($archive)->hexdigest ne $ARGV[1];
' source.tgz 4f0c16457c87def295a994e9c4ba397a8baafad96cefaf2d61483125f90ff974
tar -xzf source.tgz
cd "$dist"

# Full's bmake launches recipes through /bin/sh, which the app cannot execute.
# Use the same ParseXS API as xsubpp, with the target typemap taking precedence.
perl -MExtUtils::ParseXS -e '
    my $parser = ExtUtils::ParseXS->new;
    $parser->process_file(filename => "CSV_XS.xs", output => "CSV_XS.c",
                          linenumbers => 0, typemap => [$ARGV[0]]);
    exit($parser->report_error_count ? 1 : 0);
' "$perl_sdk/typemap"

# Full normally injects target, exception and unwind options through the clang driver.
unset CCC_OVERRIDE_OPTIONS
"${CC:-clang}" --target=wasm32-wasip1 --sysroot="$sysroot" -resource-dir "$resource" \
    -c -O2 -fPIC -fvisibility=default -fwrapv -fno-strict-aliasing \
    -mllvm -wasm-enable-sjlj -mllvm -wasm-use-legacy-eh=true \
    -D_GNU_SOURCE -DNO_ENV_ARRAY_IN_MAIN \
    -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_PROCESS_CLOCKS \
    "-DVERSION=\"$version\"" "-DXS_VERSION=\"$version\"" \
    -I"$perl_sdk/compat" -include wasi-perl-libc.h -I"$perl_sdk/CORE" \
    CSV_XS.c -o CSV_XS.o
"${LD:-wasm-ld}" --shared --unresolved-symbols=import-dynamic --no-entry \
    --export=boot_Text__CSV_XS CSV_XS.o -o CSV_XS.wasm

if [ ! -s CSV_XS.pm ] || [ ! -s CSV_XS.wasm ]; then
    printf 'Expected both CSV_XS.pm and CSV_XS.wasm after linking\n' >&2
    exit 1
fi
mkdir -p pending/Text pending/auto/Text/CSV_XS
cp CSV_XS.pm pending/Text/CSV_XS.pm
cp CSV_XS.wasm pending/auto/Text/CSV_XS/CSV_XS.wasm
mv pending "$out/lib"
printf 'Installed Text::CSV_XS %s in %s/lib\n' "$version" "$out"
