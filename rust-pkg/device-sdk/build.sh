#!/usr/bin/env bash
# Build the downloadable SDK overlay from the same inputs as build-fork.sh.
set -euo pipefail
export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1
unset CDPATH CCC_OVERRIDE_OPTIONS
if [[ ( $# != 1 && $# != 3 ) || ! -d $1 ]]; then
  echo "Usage: $0 EXISTING_OUTPUT_DIRECTORY [POSTLINK_PAYLOAD TRUSTED_SHA256SUMS]" >&2
  exit 2
fi
out=$(cd "$1" && pwd -P)
here=$(cd "$(dirname "$0")" && pwd -P)
work=$(mktemp -d "$out/.ashell-posix-sdk.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
# shellcheck source=../wasi-env.sh
source "$here/../wasi-env.sh" "$work" || exit
pin=$(cat "$here/../process-overlay-version")
stage=$work/payload
mkdir -p "$stage"/{include,lib,licenses}
checksum_roots=(include lib licenses)
if [[ $# == 3 ]]; then
  payload=${2%/}
  if [[ ! -d $payload || -L $payload || $payload == */ ]]; then
    echo "Expected a real postlink payload directory" >&2
    exit 1
  fi
  (
    cd "$payload"
    find . -mindepth 1 -print0 > "$work/postlink.entries"
    while IFS= read -r -d '' entry; do
      entry=${entry#./}
      if [[ ! $entry =~ ^[A-Za-z0-9_+./-]+$ || -L $entry ]]; then
        echo "Invalid postlink payload entry: $entry" >&2
        exit 1
      fi
      if [[ -d $entry ]]; then
        case $entry in
          tools|licenses|licenses/postlink|licenses/postlink/binaryen|licenses/postlink/wasi-libc|licenses/postlink/rust|licenses/postlink/crates) ;;
          licenses/postlink/crates/*)
            [[ ${entry#licenses/postlink/crates/} != */* ]] || exit 1 ;;
          *) echo "Unexpected postlink directory: $entry" >&2; exit 1 ;;
        esac
        mkdir -p "$stage/$entry"
        continue
      fi
      if [[ -f $entry ]]; then
        case $entry in
          tools/ashell-postlink|tools/wasm-opt.wasm|tools/ashell-fork-profile.wasm|licenses/postlink/SOURCES|licenses/postlink/ashell.txt|licenses/postlink/llvm.txt) ;;
          licenses/postlink/binaryen/LICENSE|licenses/postlink/binaryen/FP16.txt|licenses/postlink/binaryen/llvm.txt|licenses/postlink/binaryen/llvm-support.txt) ;;
          licenses/postlink/wasi-libc/LICENSE*|licenses/postlink/wasi-libc/cloudlibc.txt|licenses/postlink/wasi-libc/musl.txt|licenses/postlink/wasi-libc/musl-fts.txt|licenses/postlink/wasi-libc/dlmalloc.c|licenses/postlink/wasi-libc/emmalloc.c)
            [[ ${entry#licenses/postlink/wasi-libc/} != */* ]] || exit 1 ;;
          licenses/postlink/rust/COPYRIGHT-library.html|licenses/postlink/rust/*.txt)
            [[ ${entry#licenses/postlink/rust/} != */* ]] || exit 1 ;;
          licenses/postlink/crates/*/LICENSE*)
            [[ ${entry#licenses/postlink/crates/*/} != */* ]] || exit 1 ;;
          *) echo "Unexpected postlink file: $entry" >&2; exit 1 ;;
        esac
        mkdir -p "$stage/${entry%/*}"
        cp "$entry" "$stage/$entry"
        continue
      fi
      echo "Invalid postlink payload entry: $entry" >&2
      exit 1
    done < "$work/postlink.entries"
  )
  for entry in tools/{ashell-postlink,wasm-opt.wasm,ashell-fork-profile.wasm} \
      licenses/postlink/{SOURCES,ashell.txt,llvm.txt,binaryen/LICENSE}; do
    if [[ ! -s $stage/$entry ]]; then
      echo "Missing or empty postlink file: $entry" >&2
      exit 1
    fi
  done
  (
    cd "$stage"
    find licenses/postlink tools -type f | sort | while IFS= read -r file; do
      shasum -a 256 "$file"
    done
  ) > "$work/postlink.sha256"
  if ! cmp -s "$3" "$work/postlink.sha256"; then
    echo "Postlink payload does not match the trusted SHA-256 inventory" >&2
    exit 1
  fi
  cmp "$here/../fork-profile/LICENSE" "$stage/licenses/postlink/ashell.txt"
  checksum_roots+=(tools)
fi
cp -R "$ASHELL_WASI_OVERLAY/include/." "$stage/include/"
# Full llvm-22 hides these prototypes. The process library supplies all four.
cat >> "$stage/include/unistd.h" <<C

#ifndef ASHELL_LLVM22_FDS_H
#define ASHELL_LLVM22_FDS_H
#ifdef __cplusplus
extern "C" {
#endif
int pipe(int [2]);
int pipe2(int [2], int);
int dup(int);
int dup2(int, int);
#ifdef __cplusplus
}
#endif
#endif
C
git -C "$ASHELL_SOURCE" show "${pin}:LICENSE" > "$stage/licenses/a-shell.txt"
cp "$here/permissions-license.txt" "$stage/licenses/permissions.txt"

for mode in spawn fork; do
  mkdir "$work/$mode"
  sources=("${ashell_wasi_process_sources[@]}")
  definitions=(-DASHELL_WASI_IMAGE_SPAWN)
  link=("${ashell_wasi_process_ldflags[@]}")
  libraries=("${ashell_wasi_libs[@]}")
  if [[ $mode == fork ]]; then
    sources+=("${ashell_wasi_fork_sources[@]}")
    definitions+=(-DASHELL_WASI_IMAGE_EXEC)
    link+=("${ashell_wasi_fork_ldflags[@]}")
    libraries+=(-lsetjmp)
  fi
  objects=()
  for file in "${sources[@]}"; do
    object=$work/$mode/${file##*/}.o
    "$CC" --target=wasm32-wasip1 -O2 "${ashell_wasi_cppflags[@]}" \
      "${definitions[@]}" -c "$file" -o "$object"
    objects+=("$object")
  done
  "$AR" rcsD "$stage/lib/libashell-$mode.a" "${objects[@]}"
  {
    for flag in "${link[@]}"; do
      # Translate the shared clang -Wl,a,b arguments into wasm-ld arguments.
      printf '%s\n' "${flag#-Wl,}" | tr ',' '\n'
    done
    # Keep weak hooks and wrap definitions even when only libc calls them.
    printf '%s\n' --whole-archive "-lashell-$mode" --no-whole-archive "${libraries[@]}"
  } > "$stage/$mode.rsp"
done
: > "$stage/ordinary.rsp"
# The include path is supplied by the consumer after resolving the install root.
printf '%s\n' "${ashell_wasi_cppflags[@]:1}" > "$stage/posix-compile.rsp"
{
  printf 'format=1\ntarget=wasm32-wasip1\nprocess_abi=ashell_v1\nwasi_sdk=34.0\nllvm_package=llvm-22\n'
  printf 'process_overlay=%s\n' "$pin"
  (cd "$here/.." && shasum -a 256 root.c permissions.c wasi-env.sh)
  if [[ $# == 3 ]]; then printf 'postlink=1\n'; fi
} > "$stage/MANIFEST"
archive=ashell-posix-sdk.tar.gz
(
  cd "$stage"
  find "${checksum_roots[@]}" -type f | sort | while IFS= read -r file; do
    shasum -a 256 "$file"
  done > SHA256SUMS
  shasum -a 256 MANIFEST ./*.rsp >> SHA256SUMS
  # The pinned tools emit deterministic archives. Normalize tar metadata and
  # ordering independently of the host account, checkout mtime and umask.
  find "$stage" -type d -exec chmod 755 {} +
  find "$stage" -type f -exec chmod 644 {} +
  if [[ $# == 3 ]]; then chmod 755 tools/ashell-postlink; fi
  find "$stage" -exec touch -t 200001010000 {} +
  find ./ -mindepth 1 | sort | bsdtar -cf - --format ustar --uid 0 --gid 0 \
    --uname root --gname root --no-recursion -T - | gzip -n > "$work/$archive"
)
(cd "$work" && shasum -a 256 "$archive" > "$archive.sha256")
mv -f "$work/$archive" "$work/$archive.sha256" "$out/"
