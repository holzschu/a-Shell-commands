#!/usr/bin/env bash
# Build the public guest against the pinned process overlay and WASI SDK 34.
set -euo pipefail
unset CDPATH
if [[ $# != 2 || ( $2 != baseline && $2 != candidate ) ]]; then
  printf 'Usage: %s NEW_WORK_DIRECTORY baseline|candidate\n' "$0" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
sdk=${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34}
app=${ASHELL_SOURCE:-"$here/../process-overlay"}
grep -Fxq '34.0' "$sdk/VERSION"
mkdir "$1"
work=$(cd "$1" && pwd)
git -C "$app" archive "$(<"$here/process-overlay-version")" wasm-process | tar -xf - -C "$work"
overlay=$work/wasm-process
resolver=$overlay/cwd.c
wraps=(--wrap=__wasilibc_find_relpath --wrap=__wasilibc_find_relpath_alloc --wrap=chdir)
if [[ $2 == candidate ]]; then
  resolver=$here/root.c
  wraps+=(--wrap=__wasilibc_find_abspath --wrap=getcwd
    --wrap=ashell_process_spawn_at --wrap=ashell_process_exec_at)
fi
"$sdk/bin/clang" -O2 -Wall -Wextra -Werror -I"$overlay/include" -D_DEFAULT_SOURCE \
  -D_WASI_EMULATED_SIGNAL -DASHELL_WASI_IMAGE_EXEC -DASHELL_WASI_IMAGE_SPAWN \
  "$here/root-test.c" "$overlay/process.c" "$here/permissions.c" "$resolver" \
  "${wraps[@]/#/-Wl,}" -Wl,--wrap=chmod -o "$work/root-test.wasm"
run() { node --no-warnings "$here/root-test.cjs" "$work/root-test.wasm" "$1"; }
run legacy
if [[ $2 == baseline ]]; then
  status=0
  run tagged >"$work/tagged.log" 2>&1 || status=$?
  grep -Fx 'absolute open after dup2: Not a directory' "$work/tagged.log"
  test "$status" -eq 1
else
  run tagged
  run root-only
  run error
fi
