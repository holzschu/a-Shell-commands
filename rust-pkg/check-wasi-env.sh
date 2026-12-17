#!/usr/bin/env bash
# Build an ordinary Autoconf project and hand its object to the indexed linker.
set -euo pipefail
unset CDPATH
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-wasi-check.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$here/fork-profile/pipe.c" .
cat > configure.ac <<'AUTOCONF'
AC_INIT([pipe-probe], [1])
AC_CONFIG_SRCDIR([pipe.c])
AC_PROG_CC
AC_CHECK_HEADERS([sys/wait.h], [], [AC_MSG_ERROR([missing process header])])
AC_CHECK_FUNCS([clock], [], [AC_MSG_ERROR([missing emulated process clocks])])
AC_CONFIG_FILES([Makefile])
AC_OUTPUT
AUTOCONF
cat > Makefile.in <<'MAKE'
CC = @CC@
CPPFLAGS = @CPPFLAGS@
CFLAGS = @CFLAGS@
all: pipe.o
MAKE
autoconf
# shellcheck source=./wasi-env.sh
source "$here/wasi-env.sh" "$work" || exit
./configure --build="$(cc -dumpmachine)" --host="$ASHELL_WASI_HOST"
make
bash "$here/build-fork.sh" "$work/pipe.wasm" "$work/pipe.o"
wasm-tools validate "$work/pipe.wasm"
wasm-tools print "$work/pipe.wasm" > pipe.wat
grep -Fq '(import "ashell_v1" "process_fork"' pipe.wat
grep -Fq '(import "ashell_v1" "process_wait"' pipe.wat
echo 'WASI configure/make and indexed link passed'
