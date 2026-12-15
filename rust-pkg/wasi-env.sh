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
  app=$(CDPATH='' cd -- "${ASHELL_SOURCE:-"$here/../process-overlay"}" && pwd -P) || return
  if [[ -e "$build/wasm-process" || -L "$build/wasm-process" ]]; then
    echo "Overlay directory already exists: $build/wasm-process" >&2
    return 1
  fi
  # The app checkout can be on a different commit from the build pin.
  (set -o pipefail; git -C "$app" archive "$pin" wasm-process | tar -xf - -C "$build") || return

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
  export CPPFLAGS="${ashell_wasi_cppflags[*]}" LIBS="${ashell_wasi_libs[*]}"
}

ashell_wasi_env "$@"
