#!/bin/bash
# Run the recipe through configure and compile only the reported failing object.
set -euo pipefail
unset CDPATH
here=$(cd "$(dirname "$0")" && pwd)
inputs=$(cd "${1:?pass the directory containing the pinned archives}" && pwd -P)
export LYNX_TARGET_CURSES
LYNX_TARGET_CURSES=$(cd "${2:?pass a prebuilt WASI ncurses prefix from lynx/build.sh}" && pwd -P)
test -s "$LYNX_TARGET_CURSES/include/curses.h"
test -s "$LYNX_TARGET_CURSES/lib/libncursesw.a"
work=${3:?pass a new absolute directory for test receipts}
sdk=$(cd "${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34}" && pwd -P)
export LYNX_REAL_CLANG="$sdk/bin/clang"
mkdir "$work"
mkdir -p "$work/bin" "$work/sdk/bin" "$work/pkgconfig"
ln -s "$sdk"/{VERSION,share} "$work/sdk/"
ln -s "$sdk"/bin/{llvm-ar,llvm-nm,llvm-ranlib} "$work/sdk/bin/"
cat > "$work/sdk/bin/clang" <<'CLANG'
#!/bin/sh
exec "$LYNX_REAL_CLANG" --no-default-config -Wl,--fatal-warnings "$@"
CLANG

# The host metadata supplies include flags even when -lncursesw resolves to
# the target archive. Neither metadata source should reach the target compiler.
cat > "$work/pkgconfig/ncursesw.pc" <<'PC'
Name: ncursesw
Description: Host ncurses metadata fixture
Version: 6.6
Cflags: -I/usr/local/include/ncursesw -DLYNX_HOST_PKG_CONFIG
Libs: -lncursesw
PC
cat > "$work/bin/ncursesw-config" <<'CURSES'
#!/bin/sh
case "$1" in
    --cflags) echo '-I/usr/local/include/ncursesw -DLYNX_HOST_NCURSES_CONFIG' ;;
    --libs) echo '-lncursesw' ;;
    --version) echo '6.6' ;;
    *) exit 1 ;;
esac
CURSES
for helper in ncursesw-config ncursesw6-config ncursesw5-config; do
    if [[ $helper != ncursesw-config ]]; then
        ln -s ncursesw-config "$work/bin/$helper"
    fi
    ln -s ncursesw-config "$work/bin/wasm32-unknown-wasi-$helper"
done

# Supply the prebuilt dependency at the make boundary. At the Lynx make
# invocation, use the generated makefile to compile the one affected object.
cat > "$work/bin/make" <<'MAKE'
#!/bin/bash
set -euo pipefail
case "${PWD##*/}" in
    curses)
        if [[ $* == '-C ncurses install' ]]; then
            ln -s "$LYNX_TARGET_CURSES" ../nc
        fi
        ;;
    lynx)
        /usr/bin/make -C WWW/Library/Implementation HTAAProt.o
        exit 77
        ;;
    *) exit 1 ;;
esac
MAKE
chmod +x "$work/bin/"* "$work/sdk/bin/clang"

# A missing or unreadable fixture would make the isolation check pass trivially.
host_flags=$(PKG_CONFIG_PATH='' PKG_CONFIG_LIBDIR="$work/pkgconfig" pkg-config --cflags ncursesw)
if [[ $host_flags != *-DLYNX_HOST_PKG_CONFIG* ]]; then
    echo 'pkg-config could not read the host ncurses fixture' >&2
    exit 1
fi

failed=0
for row in pkg-config ncurses-config strict; do
    mkdir "$work/$row"
    pkg_config_libdir="$work/pkgconfig"
    row_sdk="$sdk"
    if [[ $row != pkg-config ]]; then
        pkg_config_libdir="$work/$row"
    fi
    if [[ $row == strict ]]; then
        row_sdk="$work/sdk"
    fi
    status=0
    PATH="$work/bin:$PATH" PKG_CONFIG_PATH='' PKG_CONFIG_LIBDIR="$pkg_config_libdir" WASI_SDK_PATH="$row_sdk" \
        bash "$here/build.sh" "$inputs" "$work/$row" > "$work/$row/build.log" 2>&1 || status=$?
    build=$(sed -n 's/^Build directory //p' "$work/$row/build.log")
    printf '%s exit=%s\n' "$row" "$status"
    if [[ -z $build || ! -f $build/lynx/config.log ]]; then
        cat "$work/$row/build.log"
        exit 1
    fi
    if [[ $status != 77 || ! -s $build/lynx/WWW/Library/Implementation/HTAAProt.o ]]; then
        tail -n 25 "$work/$row/build.log"
        failed=1
    fi
    if ! grep -qx 'ac_cv_func_putenv=yes' "$build/lynx/config.log"; then
        echo "putenv check failed in $row" >&2
        failed=1
    fi
    if grep -Eq -- '-DLYNX_HOST_(PKG_CONFIG|NCURSES_CONFIG)' "$build/lynx/config.log"; then
        echo 'Host ncurses flags reached the target compiler'
        failed=1
    fi
done
exit "$failed"
