#!/bin/bash
# Compile one trusted CPAN extension against exactly this Perl build.
set -euo pipefail
out=${1:?pass absolute build directory}
package=${2:?pass a module name}
version=${3:?pass its XS version}
xs=${4:?pass an absolute path to the XS source}
shift 4
[[ $package =~ ^[A-Za-z_][A-Za-z_0-9]*(::[A-Za-z_0-9]+)*$ && $version =~ ^[0-9._]+$ ]] || exit 2
root=$out/wasi-perl-0.1.0
bin=$root/build/native-install/bin
sdk=$root/build/tools/wasi-sdk
target=$root/build/target
dir=$out/addons/auto/${package//:://}
name=${package##*::}
src=$(dirname "$xs")
mkdir -p "$dir"
work=$(mktemp -d "$out/xs.XXXXXXXX")
maps=(-typemap "$target/lib/ExtUtils/typemap")
if [[ -f $src/typemap ]]; then maps+=(-typemap "$src/typemap"); fi
"$bin/perl" "$bin/xsubpp" "${maps[@]}" "$xs" > "$work/$name.c"
objects=()
index=0
for file in "$work/$name.c" "$@"; do
    object=$work/$index.o
    index=$((index + 1))
    "$root/recipes/wasi-cc" -c -O2 -fPIC -fvisibility=default -fwrapv -fno-strict-aliasing \
        -D_GNU_SOURCE -DNO_ENV_ARRAY_IN_MAIN "-DXS_VERSION=\"$version\"" "-DVERSION=\"$version\"" \
        -fmacro-prefix-map="$out/"= -I"$target" -I"$src" "$file" -o "$object"
    objects+=("$object")
done
"$sdk/bin/wasm-ld" --shared --unresolved-symbols=import-dynamic --no-entry \
    --export="boot_${package//::/__}" "${objects[@]}" -o "$dir/$name.wasm"
wasm-tools validate --features=legacy-exceptions "$dir/$name.wasm"
