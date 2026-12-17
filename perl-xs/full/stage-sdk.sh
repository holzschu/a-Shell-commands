#!/bin/sh
# Stage the headers from the build that produced perl-xs.wasm.
set -eu

if [ "$#" -ne 2 ]; then
    printf 'Usage: %s PERL_BUILD_DIR NEW_SDK_DIR\n' "$0" >&2
    exit 2
fi

source=$1/wasi-perl-0.1.0
target=$source/build/target
compat=$source/recipes/include
out=$2

if ! { grep -Eq '^#define[[:space:]]+OSNAME[[:space:]]+"wasi"' "$target/config.h" &&
    grep -Eq '^#define[[:space:]]+PTRSIZE[[:space:]]+4([[:space:]]|$)' "$target/config.h" &&
    grep -Eq '^#define[[:space:]]+PERL_REVISION[[:space:]]+5([[:space:]]|$)' "$target/patchlevel.h" &&
    grep -Eq '^#define[[:space:]]+PERL_VERSION[[:space:]]+42([[:space:]]|$)' "$target/patchlevel.h" &&
    grep -Eq '^#define[[:space:]]+PERL_SUBVERSION[[:space:]]+3([[:space:]]|$)' "$target/patchlevel.h" &&
    [ -s "$target/EXTERN.h" ] && [ -s "$target/perl.h" ] && [ -s "$target/XSUB.h" ] &&
    [ -s "$target/lib/ExtUtils/typemap" ] && [ -s "$compat/wasi-perl-libc.h" ] &&
    [ -s "$compat/sys/wait.h" ]; }; then
    printf 'Expected the configured WASI Perl 5.42.3 target and process headers in %s\n' "$source" >&2
    exit 1
fi

mkdir -- "$out"
mkdir -- "$out/CORE"
# Perl's installperl takes the same top-level headers for its installed CORE.
cp -- "$target/"*.h "$out/CORE/"
cp -- "$target/lib/ExtUtils/typemap" "$out/typemap"
cp -R -- "$compat" "$out/compat"
# Replace the two paths to the build host's compiler with the Full compiler.
sed -E 's/^#define (CPPSTDIN|CPPRUN) .*/#define \1 "clang -E"/' \
    "$target/config.h" > "$out/CORE/config.h"
mkdir "$out/licenses"
cp "$1/licenses/Artistic" "$1/licenses/Copying" "$1/licenses/LICENSE" \
    "$1/licenses/a-Shell" "$out/licenses/"
