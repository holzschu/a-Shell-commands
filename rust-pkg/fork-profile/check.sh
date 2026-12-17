#!/usr/bin/env bash
# Exercise the producer CLI and inspect output with independent wasm-tools.
set -euo pipefail
if [ "$#" -lt 2 ]; then
  printf 'Usage: %s PRODUCER ASYNCIFIED_WASM...\n' "$0" >&2
  exit 2
fi
producer=$1
shift
work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-fork-profile.XXXXXXXX")
printf 'Profile receipts: %s\n' "$work"
for input in "$@"; do
  name=$(basename "$input")
  output="$work/$name.indexed.wasm"
  "$producer" "$input" "$output"
  wasm-tools validate "$output"
  wasm-tools print "$output" > "$work/$name.wat"
  grep -Eq '^  \(export "__ashell_fork_v1_memory" \(memory 0\)\)' "$work/$name.wat"
  grep -Eq '^  \(export "__ashell_fork_v1_g0" \(global 0\)\)' "$work/$name.wat"
  grep -Eq '^  \(export "__ashell_fork_v1_f[0-9]+" \(func [0-9]+\)\)' "$work/$name.wat"
  if grep -Eq '^  \(start ' "$work/$name.wat"; then exit 1; fi
  "$producer" "$input" "$work/$name.rebuilt.wasm"
  cmp "$output" "$work/$name.rebuilt.wasm"
  shasum -a 256 "$input" "$output"
  if "$producer" "$output" "$work/double.wasm" > "$work/double.err" 2>&1; then exit 1; fi
  test ! -e "$work/double.wasm"
  grep -F 'reserved export' "$work/double.err"
done

# Derived adversarial inputs keep the otherwise-valid ABI and module structure.
reject() {
  local name=$1 diagnostic=$2
  shift 2
  wasm-tools parse "$work/$name.wat" -o "$work/$name.wasm"
  wasm-tools validate "$work/$name.wasm"
  if "$producer" "$@" "$work/$name.wasm" "$work/$name.out.wasm" > "$work/$name.stderr" 2>&1; then exit 1; fi
  grep -F "$diagnostic" "$work/$name.stderr"
  test ! -e "$work/$name.out.wasm"
}
wasm-tools print "$1" > "$work/base.wat"
awk '/\(export "asyncify_get_state"/ { sub(/asyncify_get_state/, "missing_get_state") } { print }' \
  "$work/base.wat" > "$work/uninstrumented.wat"
reject uninstrumented 'missing asyncify_get_state'
# Insert the extra global after existing globals so their indexes do not move.
awk '/^  \(export / && !inserted { print "  (global (mut f32) (f32.const 1))"; inserted = 1 } { print }' \
  "$work/base.wat" > "$work/float.wat"
reject float 'mutable global is not i32 or i64'
awk '/^\)$/ { print "  (data \"passive\")" } { print }' \
  "$work/base.wat" > "$work/passive.wat"
reject passive 'passive data segment'
awk '/^\)$/ { print "  (func $deferred)"; print "  (start $deferred)" } { print }' \
  "$work/base.wat" > "$work/start.wat"
wasm-tools parse "$work/start.wat" -o "$work/start.wasm"
"$producer" "$work/start.wasm" "$work/deferred.wasm"
wasm-tools print "$work/deferred.wasm" > "$work/deferred.wat"
grep -F "(export \"__ashell_fork_v1_start\" (func \$deferred))" "$work/deferred.wat"
if grep -Eq '^  \(start ' "$work/deferred.wat"; then exit 1; fi
# A numeric exception tag has no identity-bearing payload to snapshot.
awk '/^\)$/ { print "  (tag $witness (param i32))"; print "  (func i32.const 1 throw $witness)" } { print }' \
  "$work/base.wat" > "$work/exception.wat"
wasm-tools parse "$work/exception.wat" -o "$work/exception.wasm"
"$producer" --numeric-eh "$work/exception.wasm" "$work/exception.indexed.wasm"
wasm-tools validate "$work/exception.indexed.wasm"
wasm-tools print "$work/exception.indexed.wasm" > "$work/exception.indexed.wat"
grep -F "(tag \$witness" "$work/exception.indexed.wat"
grep -F "throw \$witness" "$work/exception.indexed.wat"
awk '/^\)$/ { print "  (tag (param exnref))" } { print }' "$work/base.wat" > "$work/exception-ref.wat"
reject exception-ref 'exception tag payload contains a reference' --numeric-eh
awk '/^\)$/ { print "  (func ref.null exn throw_ref)" } { print }' "$work/base.wat" > "$work/throw-ref.wat"
reject throw-ref 'exception references are not supported across fork' --numeric-eh
awk '/^\)$/ { print "  (func (block (result exnref) (try_table (catch_all_ref 0)) unreachable) drop)" } { print }' \
  "$work/base.wat" > "$work/catch-ref.wat"
reject catch-ref 'exception references are not supported across fork' --numeric-eh
printf 'fork-profile-ok\n'
