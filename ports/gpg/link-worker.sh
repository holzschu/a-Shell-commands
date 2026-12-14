#!/bin/bash
# Finish a native.sh build from its verified tree.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "${1:?pass the build directory}"
root=$PWD
platform=${2:?use iphoneos or iphonesimulator}
case "$platform" in
    iphoneos) target=arm64-apple-ios26.0; expected=IOS ;;
    iphonesimulator) target=arm64-apple-ios26.0-simulator; expected=IOSSIMULATOR ;;
    *) exit 2 ;;
esac
cc=(xcrun --sdk "$platform" clang -target "$target" -isysroot "$(xcrun --sdk "$platform" --show-sdk-path)" -O2 -fvisibility=hidden)
cd gnupg-2.5.24
# Signal disposition belongs to the worker. Block SIGPIPE on the calling thread only.
sed -i '' '/gnupg_init_signals (0, emergency_cleanup);/d; /gnupg_block_all_signals ();/d' g10/gpg.c
make -C g10 -j2 -f Makefile -f - cli.a > "$root/cli.log" 2>&1 <<'MAKE'
cli.a: $(gpg_OBJECTS)
	$(AR) rcs $@ $^
MAKE
xcrun libtool -static -o "$root/core.a" g10/cli.a agent/embedded.a kbx/libkeybox.a \
    common/libcommonpth.a regexp/libregexp.a common/libgpgrl.a \
    "$root"/prefix/lib/{libgcrypt,libassuan,libnpth,libgpg-error}.a
cd "$root"
objcopy=${OBJCOPY:-/opt/homebrew/opt/llvm/bin/llvm-objcopy}
"$objcopy" --redefine-sym _main=_ashell_gpg_cli \
    --redefine-sym _exit=_ashell_gpg_exit --redefine-sym __exit=_ashell_gpg_exit \
    --redefine-sym _raise=_ashell_gpg_raise --redefine-sym _kill=_ashell_gpg_kill \
    --redefine-sym _abort=_ashell_gpg_abort --redefine-sym _atexit=_ashell_gpg_atexit \
    --redefine-sym _read=_ashell_gpg_read --redefine-sym _write=_ashell_gpg_write \
    core.a isolated.a
"${cc[@]}" -Wall -Wextra -Werror -I prefix/include -c "$here/worker.c" -o worker.o
xcrun libtool -static -o libashell-gpg.a worker.o isolated.a
"${cc[@]}" -Wl,-dead_strip "$here/harness.c" libashell-gpg.a -liconv -lz -lbz2 -o gpg-worker
file gpg-worker
if [[ $platform == iphonesimulator ]]; then codesign --verify gpg-worker; fi
xcrun vtool -show-build gpg-worker > platform.log
grep -E "platform $expected$" platform.log
xcrun lipo -verify_arch arm64 gpg-worker
otool -L gpg-worker > linkage.log
if tail -n +2 linkage.log | grep -vE '^[[:space:]]+/usr/lib/'; then exit 1; fi
nm gpg-worker > symbols.log
for symbol in ashell_gpg_main embedded_agent_connect start_command_handler assuan_socket_connect_fd npth_create gcry_pk_sign; do
    grep -E " [Tt] _$symbol$" symbols.log
done
grep ' U _CCRandomGenerateBytes$' symbols.log
grep ' U _socketpair$' symbols.log
if grep -E ' U _(_?exit|abort|atexit|v?fork|exec[a-z]*|posix_spawnp?|system|popen|raise)$' symbols.log; then exit 1; fi
if [[ $platform == iphonesimulator ]]; then
    cp "$here/test.sh" .
fi
cp "$here/worker.h" .
shasum -a 256 libashell-gpg.a gpg-worker
