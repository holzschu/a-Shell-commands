#!/usr/bin/env bash
# Exercise the archive producer and link against both real Full sysroots.
set -euo pipefail
export LC_ALL=C
unset CDPATH CCC_OVERRIDE_OPTIONS
here=$(cd "$(dirname "$0")" && pwd)
samurai=
case $#:${1-} in
  4:--samurai)
    inputs=$2
    sdk_archive=$3
    samurai=$4
    if [[ ! -f $samurai/build.c || ! -f $samurai/samu.c ]]; then
      echo "Expected an unpacked Samurai 1.3 source directory: $samurai" >&2
      exit 2
    fi
    samurai=$(cd "$samurai" && pwd)
    ;;
  2:*)
    inputs=$1
    out=$2
    ;;
  *)
    echo "Usage: $0 RELEASE_ARCHIVES_DIR OUTPUT_DIR" >&2
    echo "       $0 --samurai RELEASE_ARCHIVES_DIR SDK_ARCHIVE SAMURAI_SOURCE_DIR" >&2
    exit 2
    ;;
esac
work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-device-sdk-check.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
wasi=${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34.0}
archive=ashell-posix-sdk.tar.gz
if [[ -z $samurai ]]; then
  mkdir "$work/first" "$work/second"
  bash "$here/build.sh" "$work/first"
  (umask 077; bash "$here/build.sh" "$work/second")
  cmp "$work/first/$archive" "$work/second/$archive"
  (cd "$work/first" && shasum -a 256 -c "$archive.sha256")
  sdk_archive=$work/first/$archive
fi
mkdir "$work/sdk with spaces"
tar -xzf "$sdk_archive" -C "$work/sdk with spaces"
sdk="$work/sdk with spaces"
(cd "$sdk" && shasum -a 256 -c SHA256SUMS)
if [[ -z $samurai ]]; then
  cat > "$work/ordinary.c" <<'C'
#include <stdio.h>
int main(void) { return puts("ordinary WASI") < 0; }
C
  cat > "$work/spawn.c" <<'C'
#include <spawn.h>
#include <unistd.h>
#include <sys/wait.h>

int main(void) {
    int fds[2];
    if (pipe(fds) || dup2(fds[1], STDOUT_FILENO) < 0) return 1;
    int copy = dup(fds[0]);
    if (copy < 0 || close(copy) || close(fds[0]) || close(fds[1])) return 1;
    if (pipe2(fds, 0) || close(fds[0]) || close(fds[1])) return 1;
    char *args[] = { "child.wasm", 0 };
    pid_t pid;
    int status;
    if (posix_spawn(&pid, args[0], 0, 0, args, 0)) return 1;
    return waitpid(pid, &status, 0) != pid;
}
C
  cat > "$work/fork.c" <<'C'
#include <unistd.h>
#include <setjmp.h>
#include <sys/wait.h>

static jmp_buf saved;

int main(void) {
    if (setjmp(saved)) return 1;
    pid_t child = fork();
    if (child == 0) {
        char *args[] = { "child.wasm", 0 };
        execv(args[0], args);
        _exit(2);
    }
    if (child < 0) longjmp(saved, 1);
    return waitpid(child, 0, 0) != child;
}
C
  cat > "$work/tty.c" <<'C'
#include <ashell/tty.h>
#include <ashell/process.h>
#include <stddef.h>
#include <termios.h>

_Static_assert(sizeof(struct termios) == 44 &&
               offsetof(struct termios, c_ispeed) == 36 &&
               offsetof(struct termios, c_ospeed) == 40, "terminal wire layout");

int main(void) {
    struct termios attrs;
    return ashell_process_tty(ASHELL_TTY_GETATTR, 0, 0, &attrs) < 0;
}
C
fi
samurai_status=0
for variant in legacy modern; do
  mkdir "$work/$variant"
  case $variant in
    legacy) base=llvm-22.tar.gz; eh=true ;;
    modern) base=llvm-22-modern.tar.gz; eh=false ;;
  esac
  tar -xzf "$inputs/$base" -C "$work/$variant"
  sysroot=$work/$variant/usr
  flags=(--target=wasm32-wasip1 --sysroot="$sysroot"
    -resource-dir "$sysroot/lib/clang/22"
    -fwasm-exceptions)
  if [[ -n $samurai ]]; then
    echo "Full llvm-22 $variant Samurai 1.3 spawn qualification"
    if "$wasi/bin/clang" "${flags[@]}" "-mllvm=-wasm-use-legacy-eh=$eh" \
      -std=c99 -Werror=implicit-function-declaration \
      "-I$sdk/include" "@$sdk/posix-compile.rsp" "$samurai"/*.c \
      "-L$sdk/lib" "-Wl,@$sdk/spawn.rsp" -lunwind -o "$work/$variant/samu.wasm" &&
      wasm-tools validate "$work/$variant/samu.wasm"; then
      echo "Full llvm-22 $variant linked Samurai 1.3 with spawn.rsp"
    else
      samurai_status=1
    fi
    continue
  fi
  for mode in ordinary spawn fork; do
    compile=("${flags[@]}")
    if [[ $mode != ordinary ]]; then
      compile+=("-I$sdk/include" "@$sdk/posix-compile.rsp")
    fi
    if [[ $mode == fork ]]; then compile+=(-mllvm -wasm-enable-sjlj); fi
    "$wasi/bin/clang" "${compile[@]}" "-mllvm=-wasm-use-legacy-eh=$eh" \
      -c "$work/$mode.c" -o "$work/$mode.o"
    "$wasi/bin/clang" "${flags[@]}" "$work/$mode.o" "-L$sdk/lib" \
      "-Wl,@$sdk/$mode.rsp" -lunwind -o "$work/$mode.wasm"
    libdir=$sysroot/lib/wasm32-wasip1
    "$wasi/bin/wasm-ld" "$libdir/crt1-command.o" "$work/$mode.o" \
      "-L$sdk/lib" "-L$libdir" "@$sdk/$mode.rsp" -lc -lunwind \
      "$sysroot/lib/clang/22/lib/wasip1/libclang_rt.builtins-wasm32.a" \
      -o "$work/$mode-direct.wasm"
    wasm-tools print "$work/$mode-direct.wasm" > "$work/$mode-direct.wat"
    wasm-tools print "$work/$mode.wasm" > "$work/$mode.wat"
    symbols='^  \((import "[^"]*" "[^"]*"|export "[^"]*")'
    diff -u <(grep -Eo "$symbols" "$work/$mode-direct.wat" | sort) \
      <(grep -Eo "$symbols" "$work/$mode.wat" | sort)
  done
  if grep -Fq '(import "ashell_v1"' "$work/ordinary.wat"; then exit 1; fi
  grep -Fq '(import "ashell_v1" "process_spawn"' "$work/spawn.wat"
  grep -Fq '(import "ashell_v1" "process_wait"' "$work/spawn.wat"
  if grep -Fq '(import "ashell_v1" "process_fork"' "$work/spawn.wat"; then exit 1; fi
  grep -Fq '(import "ashell_v1" "process_fork"' "$work/fork.wat"
  grep -Fq '(export "__stack_pointer"' "$work/fork.wat"
  grep -Fq '(export "ashell_fork_grow"' "$work/fork.wat"
  # Only an explicit tty consumer should require the host terminal bridge.
  "$wasi/bin/clang" "${flags[@]}" "-I$sdk/include" "@$sdk/posix-compile.rsp" \
    "$work/tty.c" -o "$work/tty.wasm"
  wasm-tools print "$work/tty.wasm" > "$work/tty.wat"
  grep -Fq '(import "ashell_v1" "process_tty"' "$work/tty.wat"
  if grep -Fq '(import "ashell_v1" "process_tty"' "$work/spawn.wat" "$work/fork.wat"; then
    exit 1
  fi
  test "$(wasmtime run "$work/ordinary.wasm")" = "ordinary WASI"
  echo "Full llvm-22 $variant ordinary module ran in Wasmtime"
  echo "Full llvm-22 $variant sysroot links ordinary, spawn, fork and explicit tty imports"
done
if [[ -n $samurai ]]; then exit "$samurai_status"; fi
cp "$work/first/$archive" "$work/first/$archive.sha256" "$out/"
