#!/bin/bash
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
out=${1:?pass absolute build directory}
package=${2:?pass a module name}
xs=${3:?pass an XS source path}
[[ $package =~ ^[A-Za-z_][A-Za-z_0-9]*(::[A-Za-z_][A-Za-z_0-9]*)*$ ]] || exit 2
root=$out/wasi-perl-0.1.0
bin=$root/build/native-install/bin
sdk=$root/build/tools/$(sed -n 's/^WASI_SDK_NAME=//p' "$root/scripts/lib.sh")
dir=${4:-$out/lib}/auto/${package//:://}
mkdir -p "$dir"
name=${package##*::}
"$bin/perl" "$bin/xsubpp" "$xs" > "$out/$name.c"
"$sdk/bin/clang" -O2 -mllvm -wasm-enable-sjlj -mllvm -wasm-use-legacy-eh=false -fwrapv -D_GNU_SOURCE -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID \
    -D_WASI_EMULATED_PROCESS_CLOCKS -I"$root/recipes/include" -include wasi-perl-libc.h \
    -I"$root/build/target" -I"$src" -include "$src/guest.h" -nostdlib -Wl,--no-entry \
    -Wl,--export="boot_${package//::/__}" -Wl,--strip-all "$out/$name.c" -o "$dir/$name.wasm"
wasm-tools validate "$dir/$name.wasm"
