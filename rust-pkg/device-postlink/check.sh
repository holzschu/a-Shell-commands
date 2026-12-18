#!/usr/bin/env bash
# Compare the offline post-link entry with the host build-fork pipeline.
set -euo pipefail
unset CDPATH
if (( $# < 1 || $# > 2 )); then
  echo "Usage: $0 NEW_WORK_DIR [WASM_OPT_WASI.wasm]" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd -P)
optimizer=
if (( $# == 2 )); then
  optimizer=$(cd "$(dirname "$2")" && pwd -P)/${2##*/}
  wasm-tools validate -f wasm2,-simd,exceptions,-legacy-exceptions,-threads "$optimizer"
fi
mkdir -- "$1"
work=$(cd "$1" && pwd -P)
mkdir "$work/tools" "$work/bin"
indexer=$(bash "$here/build-indexer.sh" "$work/cargo")
cp "$indexer" "$work/tools/ashell-fork-profile.wasm"
export CARGO_TARGET_DIR="$work/cargo"
export POSTLINK_NATIVE_OPT
POSTLINK_NATIVE_OPT=$(command -v wasm-opt)
export POSTLINK_CHECK_WORK="$work"
export RUSTC
RUSTC=$(rustup which --toolchain "$(<"$here/../rust-toolchain-version")" rustc)

# Capture the exact raw linker output from the host pipeline.
cat > "$work/capture-opt" <<'CAPTURE'
#!/bin/bash
set -euo pipefail
if [[ $1 == --version ]]; then
  exec "$POSTLINK_NATIVE_OPT" "$@"
fi
cp -- "$1" "$POSTLINK_CHECK_WORK/raw.wasm"
exec "$POSTLINK_NATIVE_OPT" "$@"
CAPTURE
chmod +x "$work/capture-opt"
WASM_OPT="$work/capture-opt" bash "$here/../build-fork.sh" \
  "$work/host.wasm" "$here/../fork-profile/pipe.c"

# Wasmtime supplies the same WASI file/argv interface as the device command.
# With no guest optimizer supplied, use the native optimizer at this boundary
# to check the launcher and real WASI indexer before the provider is built.
if [[ -n $optimizer ]]; then
  cp "$optimizer" "$work/tools/wasm-opt.wasm"
else
  ln -s "$POSTLINK_NATIVE_OPT" "$work/tools/wasm-opt.wasm"
fi
cat > "$work/bin/wasmkit" <<'RUNTIME'
#!/bin/bash
set -eu
if [[ ${POSTLINK_HOST_OPT:-0} == 1 && ${1##*/} == wasm-opt.wasm ]]; then
  shift
  exec "$POSTLINK_NATIVE_OPT" "$@"
fi
exec wasmtime run -W exceptions=y --dir "$POSTLINK_CHECK_WORK::$POSTLINK_CHECK_WORK" "$@"
RUNTIME
chmod +x "$work/bin/wasmkit"
export PATH="$work/bin:$PATH"
if [[ -z $optimizer ]]; then
  export POSTLINK_HOST_OPT=1
fi

if [[ -n $optimizer ]]; then
  wasmkit "$work/tools/wasm-opt.wasm" --version | grep -Eq '^wasm-opt version 133([[:space:]]|$)'
fi
wasm-tools validate -f wasm2,-simd "$indexer"
cp "$here/ashell-postlink" "$work/tools/"
(
  cd "$work"
  sh tools/ashell-postlink raw.wasm 'fork pipe.wasm'
)
wasm-tools validate -f wasm2,-simd "$work/fork pipe.wasm"
cmp "$work/host.wasm" "$work/fork pipe.wasm"
shasum -a 256 "$work/host.wasm" "$work/fork pipe.wasm"
echo 'Host and SDK fork post-link outputs match byte for byte'

# Retain the native fixture output for comparison with the Full and Mini runs.
cc "$here/../fork-profile/pipe.c" -o "$work/host-pipe"
"$work/host-pipe" > "$work/pipe.expected"
grep -Fxq 'fork/exec pipe passed' "$work/pipe.expected"

(
  cd "$work"
  reject() {
    local expected=$1 raw=$2 out=$3
    if sh tools/ashell-postlink "$raw" "$out" > failure.log 2>&1; then
      echo "Post-link unexpectedly accepted $raw -> $out" >&2
      exit 1
    fi
    grep -F "$expected" failure.log
  }

  reject 'Output already exists' raw.wasm 'fork pipe.wasm'
  cmp host.wasm 'fork pipe.wasm'
  ln -s nonexistent symlink.wasm
  reject 'Output already exists' raw.wasm symlink.wasm
  test "$(readlink symlink.wasm)" = nonexistent
  mkdir directory.wasm
  reject 'Output already exists' raw.wasm directory.wasm
  test -z "$(ls -A directory.wasm)"
  printf 'invalid Wasm\n' > invalid.wasm
  reject 'error' invalid.wasm rejected.wasm
  test ! -e rejected.wasm

  printf '(module)\n' | wasm-tools parse - -o no-fork.wasm
  reject 'Error:' no-fork.wasm rejected.wasm
  test ! -e rejected.wasm

  for concurrent in first second; do
    (
      status=0
      sh tools/ashell-postlink raw.wasm shared.wasm > "$concurrent.log" 2>&1 || status=$?
      echo "$status" > "$concurrent.status"
    ) &
  done
  wait
  read -r first < first.status
  read -r second < second.status
  test "$((first + second))" -eq 1
  cmp host.wasm shared.wasm
  test -z "$(find . -maxdepth 1 -name '.ashell-postlink.*' -print)"
)
echo 'Post-link failures leave the destination intact'
