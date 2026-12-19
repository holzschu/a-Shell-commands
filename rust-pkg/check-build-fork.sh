#!/usr/bin/env bash
# Exercise the compiler on a POSIX pipe and a descriptor handoff.
set -euo pipefail
unset CDPATH
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-build-check.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
pin=$(<"$here/process-overlay-version")
app=${ASHELL_SOURCE:-"$here/../process-overlay"}
# Reusing a GNU build directory could package an older, unindexed timeout.
mkdir "$work/used"
echo existing > "$work/used/build.log"
if bash "$here/gnu-coreutils.sh" \
  "$work/catalog" "$work/used" "$app" "$pin" 2>"$work/gnu-error"; then exit 1; fi
grep -Fxq "GNU work directory already exists: $work/used" "$work/gnu-error"
grep -Fxq existing "$work/used/build.log"
# When both descriptors are free, the pipe write end can already be stdout.
cc -std=c17 "$here/fork-profile/pipe.c" -o "$work/pipe"
"$work/pipe" <&- >&-
cp "$here/fork-profile/pipe.c" "$work/@pipe.c"
if bash "$here/build-fork.sh" "$work/bad.wasm" "$work/@pipe.c" 2>"$work/error"; then exit 1; fi
grep -Fq 'starts with @' "$work/error"
if WASM_OPT=wasm-tools bash "$here/build-fork.sh" "$work/wrong.wasm" "$here/fork-profile/pipe.c" 2>"$work/error"; then
  exit 1
fi
grep -Fq 'wasm-opt version 133' "$work/error"
grep -Fq "$(wasm-tools --version)" "$work/error"
for name in first second; do
  bash "$here/build-fork.sh" "$work/$name.wasm" "$here/fork-profile/pipe.c"
  wasm-tools validate "$work/$name.wasm"
done
cmp "$work/first.wasm" "$work/second.wasm"
wasm-tools print "$work/first.wasm" > "$work/guest.wat"
grep -Fq '(import "ashell_v1" "process_fork"' "$work/guest.wat"
grep -Fq '(import "ashell_v1" "process_wait"' "$work/guest.wat"
# Older hosts can still run commands that do not change permissions.
if grep -Eq '\(import "ashell_v1" "process_(chmod_at|fchmod)"' "$work/guest.wat"; then exit 1; fi
grep -Fq '(import "ashell_v1" "process_exec_at"' "$work/guest.wat"
grep -Fq '(export "__ashell_fork_v1_memory"' "$work/guest.wat"
grep -Fq '(export "asyncify_start_rewind"' "$work/guest.wat"
if bash "$here/build-fork.sh" "$work/first.wasm" "$here/fork-profile/pipe.c"; then exit 1; fi
cmp "$work/first.wasm" "$work/second.wasm"
# Exercise the object and archive path used by GNU Make with our own pipe guest.
git -C "$app" archive "$pin" wasm-process/include | tar -xf - -C "$work"
sdk=$WASI_SDK_PATH/bin
"$sdk/clang" -O2 -I"$work/wasm-process/include" -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_SIGNAL \
  -Dmain=pipe_main -c "$here/fork-profile/pipe.c" -o "$work/pipe.o"
"$sdk/llvm-ar" rcs "$work/pipe.a" "$work/pipe.o"
cat > "$work/main.c" <<'EOF'
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

int pipe_main(int argc, char **argv);
int main(int argc, char **argv) {
    if (argc != 2) return pipe_main(argc, argv);
    char path[PATH_MAX + 1];
    memset(path, 'x', PATH_MAX);
    path[PATH_MAX] = 0;
    if (chmod(path, 0600) != -1 || errno != ENAMETOOLONG) return 3;
    if (chmod(argv[1], 0600)) return 1;
    int fd = open(argv[1], O_RDWR);
    if (fd < 0 || fcntl(fd, F_SETFD, FD_CLOEXEC) || fchmod(fd, 0640) || close(fd)) return 2;
    return fchmod(fd, 0600) != -1 || errno != EBADF;
}
EOF
"$sdk/clang" -c "$work/main.c" -o "$work/main.o"
bash "$here/build-fork.sh" "$work/reexec.wasm" "$work/main.o" "$work/pipe.a"
wasm-tools validate "$work/reexec.wasm"
wasm-tools print "$work/reexec.wasm" > "$work/reexec.wat"
grep -Fq '(import "ashell_v1" "process_fd_flags"' "$work/reexec.wat"
grep -F '"ashell_v1" "process_chmod_at"' "$work/reexec.wat" | grep -Fq '(param i32 i32 i32 i32) (result i32)'
grep -F '"ashell_v1" "process_fchmod"' "$work/reexec.wat" | grep -Fq '(param i32 i32) (result i32)'
grep -Fq '(import "ashell_v1" "process_exec_at"' "$work/reexec.wat"
echo 'fork/exec build passed'

# A spawn-only command needs image lookup and wait, without the fork transform.
cat > "$work/spawn.c" <<'EOF'
#include <spawn.h>
#include <sys/wait.h>

extern char **environ;

int main(void) {
    char *args[] = {"echo", "spawned", 0};
    pid_t child;
    int status;
    if (posix_spawnp(&child, args[0], 0, 0, args, environ)) return 1;
    return waitpid(child, &status, 0) != child || !WIFEXITED(status) || WEXITSTATUS(status);
}
EOF
WASM_OPT="$work/missing-wasm-opt" \
  bash "$here/build-fork.sh" --spawn "$work/spawn.wasm" "$work/spawn.c"
wasm-tools validate "$work/spawn.wasm"
wasm-tools print "$work/spawn.wasm" > "$work/spawn.wat"
grep -Fq '(import "ashell_v1" "process_spawn_at"' "$work/spawn.wat"
grep -Fq '(import "ashell_v1" "process_wait"' "$work/spawn.wat"
if grep -Eq '\(import "ashell_v1" "process_fork"|\(export "(__ashell_fork_|asyncify_)' "$work/spawn.wat"; then
  echo 'Unexpected fork or Asyncify symbols in the spawn-only command' >&2
  exit 1
fi
echo 'spawn-only build passed'
