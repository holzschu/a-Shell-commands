#!/usr/bin/env bash
# Source with an existing build directory to configure a WASI Preview 1 build.
ashell_wasi_env() {
  local build sdk here version pin app
  build=$(CDPATH='' cd -- "${1:?pass an existing build directory}" && pwd -P) || return
  sdk=$(CDPATH='' cd -- "${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34}" && pwd -P) || return
  if ! IFS= read -r version < "$sdk/VERSION" || [[ $version != 34.0 ]]; then
    echo 'WASI_SDK_PATH must point to WASI SDK 34.0.' >&2
    return 1
  fi
  here=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || return
  pin=$(<"$here/process-overlay-version") || return
  app=${ASHELL_SOURCE:-"$here/../process-overlay"}
  # Validate the named Git root without searching its parents.
  if [[ ! -d "$app" ]] || {
    ! git rev-parse --resolve-git-dir "$app/.git" >/dev/null 2>&1 &&
    ! git rev-parse --resolve-git-dir "$app" >/dev/null 2>&1
  }; then
    printf 'No a-Shell Git checkout at ASHELL_SOURCE=%s\n' "$app" >&2
    echo 'Set ASHELL_SOURCE to a holzschu/a-shell checkout or follow the setup in rust-pkg/README.md.' >&2
    return 1
  fi
  if ! GIT_NO_LAZY_FETCH=1 git -C "$app" rev-parse --verify --quiet "$pin^{commit}" >/dev/null; then
    printf 'Missing wasm-process revision %s in ASHELL_SOURCE=%s\n' "$pin" "$app" >&2
    printf 'Fetch it with: git -C %q fetch https://github.com/holzschu/a-shell.git %s\n' "$app" "$pin" >&2
    return 1
  fi
  app=$(CDPATH='' cd -- "$app" && pwd -P) || return
  if [[ -e "$build/wasm-process" || -L "$build/wasm-process" ]]; then
    echo "Overlay directory already exists: $build/wasm-process" >&2
    return 1
  fi
  # The app checkout can be on a different commit from the build pin.
  (set -o pipefail; git -c tar.umask=0002 -C "$app" archive "$pin" wasm-process | tar -xf - -C "$build") || return

  export WASI_SDK_PATH="$sdk"
  export ASHELL_SOURCE="$app"
  export ASHELL_WASI_HOST=wasm32-unknown-wasi
  export ASHELL_WASI_OVERLAY="$build/wasm-process"
  export CC="$sdk/bin/clang" CXX="$sdk/bin/clang++"
  export AR="$sdk/bin/llvm-ar" RANLIB="$sdk/bin/llvm-ranlib" NM="$sdk/bin/llvm-nm" STRIP="$sdk/bin/llvm-strip"
  ashell_wasi_cppflags=("-I$ASHELL_WASI_OVERLAY/include" -D_DEFAULT_SOURCE
    -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_MMAN
    -D_WASI_EMULATED_PROCESS_CLOCKS)
  ashell_wasi_libs=(-lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-mman
    -lwasi-emulated-process-clocks)
  ashell_wasi_process_sources=("$ASHELL_WASI_OVERLAY"/{process,signals,fd-flags,resources,identity}.c "$here/root.c" "$here/permissions.c")
  ashell_wasi_process_ldflags=("-Wl,--wrap=fcntl,--wrap=chdir,--wrap=getcwd,--wrap=chmod,--wrap=fchmod"
    "-Wl,--wrap=stat,--wrap=lstat,--wrap=fstat,--wrap=fstatat"
    "-Wl,--wrap=open,--wrap=openat,--wrap=creat,--wrap=mkdir,--wrap=mkdirat"
    "-Wl,--wrap=__wasilibc_find_abspath,--wrap=__wasilibc_find_relpath"
    "-Wl,--wrap=__wasilibc_find_relpath_alloc,--undefined=__wasilibc_find_relpath_alloc")
  ashell_wasi_fork_sources=("$ASHELL_WASI_OVERLAY"/{fork,accounts}.c)
  ashell_wasi_fork_ldflags=("-Wl,--export=__stack_pointer")
  export CPPFLAGS="${ashell_wasi_cppflags[*]}" LIBS="${ashell_wasi_libs[*]}"
}

ashell_wasi_env "$@"
