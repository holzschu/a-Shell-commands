#!/bin/bash
set -euo pipefail
unset CDPATH
src=$(cd "$(dirname "$0")" && pwd)
out=${1:?pass absolute build directory}
root=$out/wasi-perl-0.1.0
target=$root/build/target
bin=$root/build/native-install/bin
sdk=$root/build/tools/wasi-sdk
cc=$root/recipes/wasi-cc
cd "$target"

# Keep the standard built-ins and use the upstream dlopen backend for XS.
sed -e '/boot_Text__CSV_XS/d' -e '/boot_Cpanel__JSON__XS/d' perlmain.c > "$out/main.c"
"$bin/perl" "$bin/xsubpp" -noprototypes ext/DynaLoader/dl_dlopen.xs > "$out/dl.c"
"$cc" -c -O2 -D_GNU_SOURCE -DNO_ENV_ARRAY_IN_MAIN -DPERL_CORE -I. \
    -fmacro-prefix-map="$out/"= "$out/main.c" -o "$out/main.o"
"$cc" -c -O2 -D_GNU_SOURCE -DHAS_DLERROR -I. -Iext/DynaLoader \
    -fmacro-prefix-map="$out/"= "$out/dl.c" -o "$out/dl.o"
"$cc" -c -O2 "$src/loader.c" -o "$out/loader.o"

# Export the Perl API and the libc functions used by the examples. Exporting
# everything would also expose an exception tag outside the fork profile.
"$sdk/bin/llvm-nm" --defined-only --extern-only --format=posix libperl.a |
    awk '$2 ~ /^[TDBCR]$/ && $1 ~ /^(PL_|Perl_|perl_|PerlIO_|PerlIO[A-Z])/ {print "-Wl,--export-if-defined=" $1}' |
    LC_ALL=C sort -u > "$out/symbols.rsp"
printf '%s\n' -Wl,--export-if-defined={memcpy,memset,memcmp,strlen,memmove,strcmp,sprintf,strncmp,strerror,snprintf,modf,strchr,qsort,memchr,errno} >> "$out/symbols.rsp"
sed -n 's/^static_ext = *//p' Makefile | tr ' ' '\n' | sed 's/$(LIB_EXT)$/.a/' |
    grep '^lib/auto/' | grep -vE '/(Cpanel/JSON/XS|Text/CSV_XS)/' > "$out/static.rsp"
grep -q '^lib/auto/B/B.a$' "$out/static.rsp"
"$cc" -o "$out/perl.wasm" @"$out/symbols.rsp" \
    -Wl,--wrap=__wasi_proc_exit,--wrap=times,--export-table,--growable-table,--export=malloc,--export=free \
    "$out/main.o" "$out/dl.o" "$out/loader.o" @"$out/static.rsp" \
    libperl.a ../stubs/wasi-stubs.o ../stubs/wasi-posix-stubs.o -lm

wasm-opt --version | grep -Eq '^wasm-opt version 133([[:space:]]|$)'
wasm-opt "$out/perl.wasm" -O2 --all-features --disable-simd --disable-relaxed-simd --disable-compact-imports \
    --asyncify --pass-arg=asyncify-imports@ashell_v1.process_fork --translate-to-exnref \
    -o "$out/async.wasm"
rustup run "$(<"$src/../rust-pkg/rust-toolchain-version")" cargo run --release --locked \
    --manifest-path "$src/../rust-pkg/fork-profile/Cargo.toml" -- \
    --standard-eh "$out/async.wasm" "$out/perl-xs.wasm"
wasm-tools validate "$out/perl-xs.wasm"
cp ext/DynaLoader/DynaLoader.pm "$out/lib/"
sed -i '' 's/\$modfname\.none/$modfname.wasm/' "$out/lib/XSLoader.pm"
grep -q 'modfname.wasm' "$out/lib/XSLoader.pm"
sed -i '' -e "/dlext/s/'none'/'wasm'/g" -e "/^so=/s/'none'/'wasm'/" -e 's/dl_none\.xs/dl_dlopen.xs/g' \
    "$out/lib/wasm32-wasi/Config.pm" "$out/lib/wasm32-wasi/Config_heavy.pl"
# The wheel's Config predates the process overlay and the dlopen backend.
sed -i '' -E "/^(d_dlerror|d_dlopen|usedl|d_fork|d_waitpid|i_syswait)=/s/'undef'/'define'/" \
    "$out/lib/wasm32-wasi/Config_heavy.pl"
