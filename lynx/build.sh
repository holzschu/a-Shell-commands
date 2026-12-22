#!/bin/bash
set -euo pipefail
unset CDPATH
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
inputs=${1:?directory containing pinned inputs}
(cd "$inputs" && shasum -a 256 -c "$here/inputs.sha256")
P=$(mktemp -d "${2:?absolute output directory}/build.XXXXXX")
echo "Build directory $P"
export TMPDIR="$P"
SDK=$(cd "${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34}" && pwd -P)
export WASI_SDK_PATH="$SDK"
if [[ -n ${ASHELL_SOURCE:-} && $ASHELL_SOURCE != /* ]]; then
    export ASHELL_SOURCE="$PWD/$ASHELL_SOURCE"
fi
# Use the same overlay as the final link without changing the configure flags.
# shellcheck source=../rust-pkg/wasi-env.sh
(source "$here/../rust-pkg/wasi-env.sh" "$P")
export PATH="$SDK/bin:$PATH"
# ncurses_tools=$(brew --prefix ncurses)/bin
ncurses_tools=/usr/local/bin
if [[ ! -x "$ncurses_tools/tic" || ! -x "$ncurses_tools/infocmp" ]]; then
    echo 'Install Homebrew ncurses for the host tic and infocmp tools.' >&2
    exit 1
fi
cc=("$SDK/bin/clang" --target=wasm32-wasip1 --sysroot="$SDK/share/wasi-sysroot")
mkdir "$P/lynx" "$P/curses"
tar -xjf "$inputs/lynx2.9.3.tar.bz2" --strip-components=1 -C "$P/lynx"
tar -xzf "$inputs/ncurses-6.6.tar.gz" --strip-components=1 -C "$P/curses"
overlay="$P/wasm-process"
mkdir "$P/compat"
cp "$overlay"/include/{grp,pwd,termios}.h "$P/compat/"
# Preview 1 lacks netdb.h. Use only declarations, never Preview 2 libraries.
sed '/^__attribute__((const))$/d' "$SDK/share/wasi-sysroot/include/wasm32-wasip2/netdb.h" > "$P/compat/netdb.h"
echo 'extern int h_errno;' >> "$P/compat/netdb.h"
(
cd "$P/curses"
./configure --host=wasm32-unknown-wasip1 --build=aarch64-apple-darwin --prefix="$P/nc" --with-build-cc=/usr/bin/cc --without-shared --with-normal --without-debug --without-cxx --without-cxx-binding --without-ada --without-progs --without-tests --without-manpages --disable-mixed-case --disable-db-install --disable-widec --enable-overwrite --without-pthread --without-dlsym --without-termlib --disable-stripping
export CC="${cc[*]}" AR="$SDK/bin/llvm-ar" NM="$SDK/bin/llvm-nm" RANLIB="$SDK/bin/llvm-ranlib" CFLAGS="-O1 -std=gnu17 -Wno-error=implicit-function-declaration -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_PROCESS_CLOCKS" LIBS="-lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-process-clocks"; export CPPFLAGS="-I$P/compat"; export CFLAGS="$CFLAGS -D_DEFAULT_SOURCE"; export cf_cv_have_tcgetattr=yes cf_cv_sig_atomic_t=int
./configure --host=wasm32-unknown-wasi --build=aarch64-apple-darwin --prefix="$P/nc" --with-build-cc=/usr/bin/cc --without-shared --with-normal --without-debug --without-cxx --without-cxx-binding --without-ada --without-progs --without-tests --without-manpages --disable-mixed-case --disable-db-install --with-default-terminfo-dir=/usr/share/terminfo --with-terminfo-dirs=/usr/share/terminfo --with-fallbacks=xterm,xterm-256color --with-tic-path="$ncurses_tools/tic" --with-infocmp-path="$ncurses_tools/infocmp" --enable-widec --enable-ext-colors --enable-overwrite --without-pthread --without-dlsym --without-termlib --disable-stripping
make -C include -j2
make -C ncurses -j2
make -C include install
make -C ncurses install
)
(
cd "$P/lynx"
cp "$here/compat/offline.c" .
patch -p1 < "$here/https.patch"
patch -p1 < "$here/commands.patch"
patch -p1 < "$here/configure.patch"
# The private ncurses prefix already supplies the target headers and library.
env NCURSES_CONFIG=none CC="${cc[*]}" AR="$SDK/bin/llvm-ar" RANLIB="$SDK/bin/llvm-ranlib" CFLAGS="-O1 -std=gnu17 -Wno-error=implicit-function-declaration -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_PROCESS_CLOCKS" CPPFLAGS="-I$P/compat -I$P/nc/include" LDFLAGS="-L$P/nc/lib" LIBS="-lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-process-clocks" ./configure --host=wasm32-unknown-wasi --build=aarch64-apple-darwin --with-build-cc=/usr/bin/cc --disable-nls --disable-ftp --disable-dired --disable-externs --disable-finger --disable-gopher --disable-news --disable-telnet --without-ssl --without-zlib --without-bzlib --without-brotli --without-zstd --without-idn --without-libiconv-prefix --without-pkg-config --with-screen=ncursesw --with-curses-dir="$P/nc" --disable-color-style
"${cc[@]}" -std=gnu17 -I"$P/compat" -Oz -c offline.c -o offline.o
# Leave the final link and Asyncify pass to the shared package builder.
sed -i '' 's/^all: lynx[$]x$/all: $(OBJS)/' src/makefile
make -j2
echo "Lynx objects built. Linking $P/lynx.wasm with rust-pkg/build-fork.sh" >&2
# ncurses nests three 32 KiB buffers when reading a-Shell's terminfo file.
bash "$here/../rust-pkg/build-fork.sh" --stack-size=131072 "$P/lynx.wasm" src/*.o \
    WWW/Library/Implementation/libwww.a "$P/nc/lib/libncursesw.a" offline.o \
    "$overlay/tty.c" "$here/fetch.c"
wasm-tools validate "$P/lynx.wasm"
)
wasm-tools print "$P/lynx.wasm" | grep '(import ' > "$P/imports"
grep -F '"ashell_v1" "process_fork"' "$P/imports"
if grep -E '"sock_|"socket"|"connect"|"process_spawn_at"' "$P/imports"; then exit 1; fi
echo "$P/lynx.wasm"
