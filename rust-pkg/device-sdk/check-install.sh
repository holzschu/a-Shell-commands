#!/usr/bin/env bash
# Exercise stock pkg with controlled catalog and release downloads.
set -euo pipefail
export LC_ALL=C COPYFILE_DISABLE=1
unset CDPATH ASHELL_POSIX_SDK_URL ASHELL_POSIX_SDK_SHA256 ASHELL_LLVM_STOCK_ONLY
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
default_catalog=false
if [[ ${1:-} == --default ]]; then
  default_catalog=true
  shift
fi
inputs=$(cd "${1:?pass the directory containing both LLVM release archives}" && pwd -P)
source_sdk=${2:?pass a staged local catalog or a built ashell-posix-sdk.tar.gz}
work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-device-sdk-install.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export HOME="$work/home" APPNAME=a-Shell APPDIR="$work/app" FIXTURE_INPUTS="$inputs"
catalog=$work/catalog
asset=ashell-posix-sdk.tar.gz
export TMPDIR="$work/tmp" REAL_CURL FIXTURE_CATALOG="$catalog"
REAL_CURL=$(PATH=/usr/bin:/bin type -P curl)
mkdir -p "$HOME/tmp" "$HOME/Library/usr" "$TMPDIR" "$APPDIR/bin"
export PATH="$APPDIR/bin:$PATH"

for tool in chmod grep ls mkdir rm rmdir sh; do
  ln -s "$(PATH=/usr/bin:/bin type -P "$tool")" "$APPDIR/bin/$tool"
done
cat > "$APPDIR/bin/curl" <<'SH'
#!/bin/sh
set -eu
status=
for arg do
  case $arg in
    '%{http_code}') status=200 ;;
    https://raw.githubusercontent.com/holzschu/a-Shell-commands/master/*)
      path=${arg#https://raw.githubusercontent.com/holzschu/a-Shell-commands/master/}
      source=$FIXTURE_CATALOG/${path#/} ;;
    https://github.com/holzschu/a-Shell-commands/releases/download/0.1/llvm-22*.tar.gz)
      source=$FIXTURE_INPUTS/${arg##*/} ;;
    https://github.com/*/a-Shell-commands/releases/download/*/ashell-posix-sdk.tar.gz)
      source=$FIXTURE_CATALOG/sdk/ashell-posix-sdk.tar.gz ;;
    file://*) exec "$REAL_CURL" "$@" ;;
  esac
done
if [ -z "${source:-}" ]; then
  echo "Unexpected download: $*" >&2
  exit 1
fi
while [ "$#" -gt 0 ] && [ "$1" != -o ]; do shift; done
if [ "$#" -gt 0 ]; then cp "$source" "$2"; else cat "$source"; fi
printf '%s' "$status"
SH
# These two app registration callbacks have no host counterpart.
for tool in updateCommands mandocdb; do
  printf '#!/bin/sh\nexit 0\n' > "$APPDIR/bin/$tool"
done
chmod +x "$APPDIR/bin/"{curl,mandocdb,updateCommands}

if $default_catalog; then
  archive=$source_sdk
  mkdir -p "$catalog/"{packages,uninstall,sdk}
  for file in list packages/llvm-22 uninstall/llvm-22; do
    cp "$repo/$file" "$catalog/$file"
  done
  # A missing production pin must fail through pkg, just as a missing HTTP file would.
  if [[ -f $repo/sdk/llvm-22 ]]; then cp "$repo/sdk/llvm-22" "$catalog/sdk/"; fi
  cp "$archive" "$catalog/sdk/$asset"
elif [[ -d $source_sdk ]]; then
  # The update tests replace files. Keep the original CI artifact intact.
  mkdir -p "$catalog/"{packages,uninstall,sdk}
  for file in list packages/llvm-22 uninstall/llvm-22 sdk/llvm-22 "sdk/$asset"; do
    cp "$source_sdk/$file" "$catalog/$file"
  done
  archive=$source_sdk/sdk/$asset
else
  archive=$source_sdk
  mkdir "$work/input"
  cp "$archive" "$work/input/$asset"
  (cd "$work/input" && shasum -a 256 "$asset" > "$asset.sha256")
  bash "$here/stage-catalog.sh" "$work/input" "$catalog"
fi
digest() { shasum -a 256 "$1" | cut -d ' ' -f 1; }
pin() { printf '%s %s\n' "$(digest "$1")" "sdk/$asset" > "$catalog/sdk/llvm-22"; }
# Install with the generated pin. Regenerating it here masked broken catalogs.
app=${ASHELL_SOURCE:-"$repo/process-overlay"}
git -C "$app" show "$(cat "$here/../process-overlay-version"):Resources/bin/pkg" > "$APPDIR/bin/pkg"
set_catalog_server() {
  unset PKG_SERVER
  if ! $default_catalog; then export PKG_SERVER="file://$catalog$1"; fi
}
set_catalog_server /
if $default_catalog; then
  sh "$APPDIR/bin/pkg" search > "$work/search"
  tail -n +2 "$work/search" > "$work/search-list"
  cmp "$repo/list" "$work/search-list"
fi
pkg() { sh "$APPDIR/bin/pkg" "$@" llvm-22; }
# Older pkg prints Done even when the installer fails. Check the caller's
# diagnostic and disk state as well as the result reported by pkg.
rejected_install() {
  local log=$2 status=0
  pkg "$1" > "$log" 2>&1 || status=$?
  case $status in
    0) grep -Fxq Done "$log" ;;
    1) grep -Fxq 'Could not install llvm-22' "$log" ;;
    *) return "$status" ;;
  esac || { cat "$log"; return 1; }
}
remove=$HOME/Documents/.pkg/llvm-22
sdk=$HOME/Library/ashell-posix-sdk
libc=$HOME/Library/usr/lib/wasm32-wasip1/libc.a
printf 'unrelated\n' > "$HOME/Library/usr/user-file"

old_target=$HOME/Library/usr/include/wasm32-wasip2
old_clang=$HOME/Library/lib/clang/18
mkdir -p "$old_target" "$old_clang"
printf 'another package\n' > "$old_target/foreign.h"
printf 'another resource\n' > "$old_clang/foreign.txt"

# A stale removal script must never be registered, even on a fresh install.
mv "$catalog/uninstall/llvm-22" "$work/current-uninstall"
printf '#!/bin/sh\n# Stale removal script\n' > "$catalog/uninstall/llvm-22"
rejected_install install "$work/stale-uninstall.log"
mv "$work/current-uninstall" "$catalog/uninstall/llvm-22"
grep -Fq 'SHA-256 mismatch for uninstall/llvm-22' "$work/stale-uninstall.log" ||
  { cat "$work/stale-uninstall.log"; exit 1; }
test ! -e "$remove"
test ! -e "$libc"
test ! -e "$sdk"
test "$(cat "$HOME/Library/usr/user-file")" = unrelated
test "$(cat "$old_target/foreign.h")" = 'another package'
test "$(cat "$old_clang/foreign.txt")" = 'another resource'

# A missing SDK stops a normal install. The explicit stock-only install
# succeeds with the same missing download and leaves the overlay absent.
mv "$catalog/sdk/$asset" "$work/offline-sdk"
rejected_install install "$work/missing-sdk.log"
grep -Fq "sdk/$asset" "$work/missing-sdk.log" ||
  { cat "$work/missing-sdk.log"; exit 1; }
test ! -e "$libc"
test ! -e "$remove"
test ! -e "$sdk"
ASHELL_LLVM_STOCK_ONLY=1 pkg install > "$work/stock-only.log" 2>&1
if [[ ! -f $libc || ! -f $remove ]]; then
  cat "$work/stock-only.log"
  exit 1
fi
test ! -e "$sdk"
cmp "$catalog/uninstall/llvm-22" "$remove"
test "$(cat "$HOME/Library/usr/user-file")" = unrelated
mv "$work/offline-sdk" "$catalog/sdk/$asset"

# Another writer can add a header while LLVM is being unpacked.
export REAL_TAR
REAL_TAR=$(PATH=/usr/bin:/bin type -P tar)
cat > "$APPDIR/bin/tar" <<'SH'
#!/bin/sh
set -eu
case "$1:$2" in
  -tzf:*/base.tar.gz)
    # Full lists this AppleDouble record even when extraction consumes it.
    "$REAL_TAR" "$@"
    printf '%s\n' 'usr/share/._libc++'
    exit 0 ;;
  -xzf:*/base.tar.gz)
    mkdir -p "$HOME/Library/usr/include"
    printf 'concurrent header\n' > "$HOME/Library/usr/include/other-package.h" ;;
esac
exec "$REAL_TAR" "$@"
SH
chmod +x "$APPDIR/bin/tar"
if $default_catalog; then
  # The old installer left a stock sysroot and a receipt, but no inventory.
  mv "$HOME/Library/.llvm-22-files" "$work/pre-migration-inventory"
  # An older installer may have fetched the new receipt without creating an inventory.
  pkg remove > "$work/no-inventory.log" 2>&1 || :
  grep -Fq 'ASHELL_LLVM_STOCK_ONLY=1 pkg install llvm-22' "$work/no-inventory.log" ||
    { cat "$work/no-inventory.log"; exit 1; }
  test -f "$libc"
  test "$(cat "$HOME/Library/usr/user-file")" = unrelated
  inventory=$HOME/Library/.llvm-22-files
  ln -s "$HOME/Library/usr/user-file" "$inventory"
  ASHELL_LLVM_STOCK_ONLY=1 rejected_install install "$work/linked-inventory.log"
  grep -Fq 'unexpected symlink' "$work/linked-inventory.log"
  test -L "$inventory"
  mv "$inventory" "$work/saved-link"
  # Recover even on versions of pkg that discard the failed receipt.
  ASHELL_LLVM_STOCK_ONLY=1 pkg install
  cmp "$catalog/uninstall/llvm-22" "$remove"
  test -f "$inventory" && test -s "$inventory" && test ! -L "$inventory" || exit 1
  test "$(cat "$work/saved-link")" = unrelated
  test -f "$libc"
  test ! -e "$sdk"
  mv "$HOME/Library/.llvm-22-files" "$work/repaired-inventory"
  printf '#!/bin/sh\n# Legacy receipt must be replaced, never run.\nexit 1\n' > "$remove"
  pkg update
  cmp "$catalog/uninstall/llvm-22" "$remove"
  grep -Fxq usr/lib/wasm32-wasip1/libc.a "$HOME/Library/.llvm-22-files"
else
  pkg install
fi
rm "$APPDIR/bin/tar"
test "$(cat "$old_target/foreign.h")" = 'another package'
test "$(cat "$old_clang/foreign.txt")" = 'another resource'
# pkg accepts either spelling of the catalog root.
set_catalog_server ""
test -f "$remove"
if [[ $(cat "$HOME/Library/usr/include/other-package.h") != 'concurrent header' ]]; then
  echo "LLVM activation lost an unrelated header written during staging" >&2
  exit 1
fi
test -f "$libc"
test ! -e "$HOME/Library/usr/share/._libc++"
if [[ ! -f $sdk/include/spawn.h ]]; then
  echo "pkg did not install the SDK" >&2
  exit 1
fi
test -f "$sdk/lib/libashell-fork.a"
(cd "$sdk" && shasum -a 256 -c SHA256SUMS)
case ${CCC_OVERRIDE_OPTIONS:-} in
  *wasm-use-legacy-eh=false*) base=llvm-22-modern.tar.gz ;;
  *) base=llvm-22.tar.gz ;;
esac
member=$(tar -tzf "$inputs/$base" | awk '/usr\/lib\/wasm32-wasip1\/libc.a$/ { print }')
tar -xOf "$inputs/$base" "$member" > "$work/expected-libc"
cmp "$work/expected-libc" "$libc"

# A force-quit can strand an update after libc moved into the backup.
# The same lock can still belong to a live installer. Never reclaim it.
lock=$HOME/Library/.llvm-22.lock
mkdir -p "$lock/old-base/usr/lib/wasm32-wasip1"
mv "$libc" "$lock/old-base/usr/lib/wasm32-wasip1/libc.a"
rejected_install install "$work/locked.log"
grep -Fq 'keep the backup' "$work/locked.log" || { cat "$work/locked.log"; exit 1; }
cmp "$work/expected-libc" "$lock/old-base/usr/lib/wasm32-wasip1/libc.a"
test ! -e "$libc"
grep -Fq 'original PKG_SERVER' "$work/locked.log"
# After a restart the user can keep the backup and reinstall from the catalog.
mv "$lock" "$HOME/Library/llvm-22-backup"
set_catalog_server ""
pkg install
cmp "$work/expected-libc" "$libc"
cmp "$work/expected-libc" "$HOME/Library/llvm-22-backup/old-base/usr/lib/wasm32-wasip1/libc.a"

# An extraction failure must leave the previous sysroot and receipt usable.
cp "$remove" "$work/saved-receipt"
cp "$sdk/MANIFEST" "$work/saved-manifest"
cat > "$APPDIR/bin/tar" <<'SH'
#!/bin/sh
set -eu
case "$1:$2" in
  -xzf:*/base.tar.gz)
    "$REAL_TAR" "$@" usr/lib/wasm32-wasip1/libc.a
    printf 'partial write' > "$4/usr/lib/wasm32-wasip1/libc.a"
    echo "interrupted base extraction" >&2
    exit 1 ;;
esac
exec "$REAL_TAR" "$@"
SH
chmod +x "$APPDIR/bin/tar"
rejected_install update "$work/interrupted.log"
rm "$APPDIR/bin/tar"
test "$(cat "$old_target/foreign.h")" = 'another package'
test "$(cat "$old_clang/foreign.txt")" = 'another resource'
grep -Fq 'interrupted base extraction' "$work/interrupted.log" || { cat "$work/interrupted.log"; exit 1; }
cmp "$work/expected-libc" "$libc"
cmp "$work/saved-receipt" "$remove"
cmp "$work/saved-manifest" "$sdk/MANIFEST"
test ! -d "$HOME/Library/.llvm-22.lock"
mkdir -p "$work/mini/tmp"
HOME="$work/mini" APPNAME="a-Shell mini" pkg install
test ! -e "$work/mini/Library"

cp "$sdk/MANIFEST" "$work/original"
printf 'corrupt download\n' >> "$catalog/sdk/$asset"
rejected_install update "$work/bad-update.log"
grep -Fq 'SHA-256 mismatch' "$work/bad-update.log"
cmp "$work/original" "$sdk/MANIFEST"
cmp "$work/expected-libc" "$libc"

mkdir "$work/next"
tar -xzf "$archive" -C "$work/next"
printf '\n# Update fixture\n' >> "$work/next/MANIFEST"
(
  cd "$work/next"
  awk '$2 != "MANIFEST"' SHA256SUMS > new-sums
  shasum -a 256 MANIFEST >> new-sums
  mv new-sums SHA256SUMS
  # Preserve the optional post-link tools when updating a fork-capable SDK.
  tar -czf "$catalog/sdk/$asset" ./*
)
pin "$catalog/sdk/$asset"
pkg update
grep -Fq '# Update fixture' "$sdk/MANIFEST"
# pkg can print Done after a failed reinstall. Require a fresh uninstall
# receipt and both generations before testing rollback.
mv "$remove" "$work/prior-uninstall"
pkg install > "$work/reinstall.log" 2>&1
if grep -q '^llvm-22:' "$work/reinstall.log"; then
  cat "$work/reinstall.log" >&2
  exit 1
fi
cmp "$work/prior-uninstall" "$remove"
cmp "$work/next/MANIFEST" "$sdk/MANIFEST"
cmp "$work/original" "$HOME/Library/.ashell-posix-sdk.previous/MANIFEST"

# Stock-only repair restores LLVM and keeps both SDK generations offline.
mv "$catalog/sdk/$asset" "$work/offline-sdk"
mv "$libc" "$work/before-stock-repair"
ASHELL_LLVM_STOCK_ONLY=1 pkg update > "$work/stock-repair.log" 2>&1
if [[ ! -f $libc ]]; then
  cat "$work/stock-repair.log"
  exit 1
fi
cmp "$work/expected-libc" "$libc"
cmp "$work/next/MANIFEST" "$sdk/MANIFEST"
cmp "$work/original" "$HOME/Library/.ashell-posix-sdk.previous/MANIFEST"
(cd "$sdk" && shasum -a 256 -c SHA256SUMS)
(cd "$HOME/Library/.ashell-posix-sdk.previous" && shasum -a 256 -c SHA256SUMS)
cmp "$work/prior-uninstall" "$remove"
mv "$work/offline-sdk" "$catalog/sdk/$asset"

# Fail a replacement after LLVM has installed the new libc. The receipt,
# both SDK generations, and the previous sysroot must be restored.
export REAL_MV
REAL_MV=$(PATH=/usr/bin:/bin type -P mv)
cat > "$APPDIR/bin/mv" <<'SH'
#!/bin/sh
set -eu
case "$1:$2" in
  */old-sdk:*/.ashell-posix-sdk.previous)
    cmp "$FIXTURE_LIBC" "$HOME/Library/usr/lib/wasm32-wasip1/libc.a"
    printf 'another concurrent header\n' > "$HOME/Library/usr/include/rollback-survivor.h"
    echo "interrupted rollback rotation" >&2
    exit 1 ;;
esac
exec "$REAL_MV" "$@"
SH
chmod +x "$APPDIR/bin/mv"
export FIXTURE_LIBC="$work/expected-libc"
printf 'previous libc fixture\n' >> "$libc"
cp "$libc" "$work/previous-libc"
# A previously absent LLVM file must disappear again on rollback.
missing=$HOME/Library/usr/include/readline/readline.h
mv "$missing" "$work/previous-header"
cp "$HOME/Library/.llvm-22-files" "$work/previous-inventory"
cp "$catalog/sdk/$asset" "$work/update.tar.gz"
cp "$archive" "$catalog/sdk/$asset"
pin "$archive"
rejected_install update "$work/rotation.log"
rm "$APPDIR/bin/mv"
grep -Fq 'interrupted rollback rotation' "$work/rotation.log" || { cat "$work/rotation.log"; exit 1; }
cmp "$work/previous-libc" "$libc"
test ! -e "$missing"
test "$(cat "$HOME/Library/usr/include/rollback-survivor.h")" = 'another concurrent header'
cmp "$work/previous-inventory" "$HOME/Library/.llvm-22-files"
test ! -d "$HOME/Library/.llvm-22.lock"
cp "$work/expected-libc" "$libc"
mv "$work/previous-header" "$missing"
cmp "$work/prior-uninstall" "$remove"
cmp "$work/next/MANIFEST" "$sdk/MANIFEST"
cmp "$work/original" "$HOME/Library/.ashell-posix-sdk.previous/MANIFEST"
cp "$work/update.tar.gz" "$catalog/sdk/$asset"
pin "$work/update.tar.gz"
sh "$remove" --rollback
cmp "$work/original" "$sdk/MANIFEST"
(cd "$sdk" && shasum -a 256 -c SHA256SUMS)
if grep -Fxq 'postlink=1' "$work/original"; then
  test -x "$sdk/tools/ashell-postlink"
  cmp "$here/../fork-profile/LICENSE" "$sdk/licenses/postlink/ashell.txt"
fi
sh "$remove" --sdk-only
test ! -e "$sdk"
test -f "$libc"
wasi=${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34.0}
sysroot=$HOME/Library/usr
cat > "$work/stock.c" <<'C'
#include <stdio.h>
int main(void) { return puts("stock WASI after SDK removal") < 0; }
C
"$wasi/bin/clang" --target=wasm32-wasip1 --sysroot="$sysroot" \
  -resource-dir "$sysroot/lib/clang/22" -fwasm-exceptions \
  "$work/stock.c" -lunwind -o "$work/stock.wasm"
test "$(wasmtime run "$work/stock.wasm")" = 'stock WASI after SDK removal'

if $default_catalog; then
  # Roll back the first SDK deployment without restoring the legacy uninstaller.
  ASHELL_LLVM_STOCK_ONLY=1 pkg update
  test ! -e "$sdk"
  cmp "$catalog/uninstall/llvm-22" "$remove"
  pkg remove
  test ! -e "$libc"
  test ! -e "$remove"
  test "$(cat "$HOME/Library/usr/user-file")" = unrelated
fi

# Uninstall both generations and keep files belonging to the user.
pkg install
cp "$archive" "$catalog/sdk/$asset"
pin "$archive"
pkg update
mkdir "$work/user-headers"
printf 'user header\n' > "$work/user-headers/readline.h"
mv "$HOME/Library/usr/include/readline" "$work/saved-readline"
ln -s "$work/user-headers" "$HOME/Library/usr/include/readline"
if [[ $(id -u) != 0 ]]; then
  # The pinned pkg discards failed receipts. Run the installed script directly
  # for the failure, then exercise the normal package removal for the retry.
  mkdir "$sdk/locked"
  touch "$sdk/locked/item"
  chmod 500 "$sdk/locked"
  failed=false
  sh "$remove" > "$work/partial-remove.log" 2>&1 || failed=true
  chmod 700 "$sdk/locked"
  test "$failed" = true
  test -s "$HOME/Library/.llvm-22-files"
  test -f "$sdk/MANIFEST"
fi
pkg remove
test ! -e "$sdk"
test ! -e "$HOME/Library/.ashell-posix-sdk.previous"
test ! -e "$remove"
test ! -f "$libc"
test -f "$HOME/Library/usr/user-file"
test "$(cat "$old_target/foreign.h")" = 'another package'
test "$(cat "$old_clang/foreign.txt")" = 'another resource'
test "$(cat "$work/user-headers/readline.h")" = 'user header'
if [[ $# == 3 ]]; then
  postlink=$3
  # Start in a new home after the uninstall test deliberately replaced a sysroot path.
  export HOME="$work/postlink-home"
  mkdir -p "$HOME/tmp"
  remove=$HOME/Documents/.pkg/llvm-22
  sdk=$HOME/Library/ashell-posix-sdk
  # The first archive is the ordinary SDK, the third argument ships tools.
  pkg install
  test ! -e "$sdk/tools"
  cp "$postlink" "$catalog/sdk/$asset"
  pin "$postlink"
  pkg update
  test -x "$sdk/tools/ashell-postlink"
  cmp "$here/../fork-profile/LICENSE" "$sdk/licenses/postlink/ashell.txt"
  test -f "$sdk/licenses/postlink/SOURCES"
  (cd "$sdk" && shasum -a 256 -c SHA256SUMS)
  sh "$remove" --rollback
  test ! -e "$sdk/tools"
  test ! -e "$sdk/licenses/postlink"

  pkg update
  cp "$archive" "$catalog/sdk/$asset"
  pin "$archive"
  pkg update
  test ! -e "$sdk/tools"
  sh "$remove" --rollback
  (cd "$sdk" && shasum -a 256 -c SHA256SUMS)
  test -x "$sdk/tools/ashell-postlink"
  cmp "$here/../fork-profile/LICENSE" "$sdk/licenses/postlink/ashell.txt"
  pkg remove
  test ! -e "$sdk"
  test ! -e "$HOME/Library/.ashell-posix-sdk.previous"
  echo "llvm-22 $base postlink lifecycle passed"
fi
echo "llvm-22 $base pkg lifecycle passed"
