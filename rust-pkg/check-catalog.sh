#!/usr/bin/env bash
# Exercise the packer and the same catalog inspection command CI calls.
set -euo pipefail
if [[ $# != 1 || $1 != /* ]]; then
  printf 'Usage: %s NEW_ABSOLUTE_WORK_DIRECTORY\n' "$0" >&2
  exit 2
fi
recipe=$(cd "$(dirname "$0")" && pwd)
work=$1
mkdir "$work"
mkdir "$work/tree"
printf '\x00asm\x01\x00\x00\x00' > "$work/empty.wasm"
printf 'sample data\n' > "$work/tree/readme"
printf '%s\n' '{"upstream":{"target":"source","sha256":"source digest","bytes":42}}' > "$work/pins.json"
cat > "$work/launcher.sh" <<'LAUNCHER'
#!/bin/sh
exec wasmkit "$HOME/Documents/bin/mixed.wasm3" "$@"
LAUNCHER
catalog=$work/catalog

uv run "$recipe/build.py" pack-wasm "$work/empty.wasm" --name executable \
  --source "$catalog" --provenance "$work/pins.json" > "$work/executable.json"
uv run "$recipe/build.py" pack-wasm "$work/empty.wasm" --name mixed \
  --source "$catalog" --provenance "$work/pins.json" --data-tree "$work/tree" \
  --launcher "$work/launcher.sh" > "$work/mixed.json"
uv run "$recipe/build.py" pack-data "$work/tree" --name data-only \
  --source "$catalog" --provenance "$work/pins.json" > "$work/data-only.json"

inspect() {
  uv run "$recipe/build.py" inspect-catalog "$1"
}

inspect "$catalog" > "$work/valid.out"
for label in executable mixed 'mixed data' 'data-only data'; do
  grep -Fq "| $label |" "$work/valid.out"
done
test "$(wc -l < "$work/valid.out")" -eq 6
uv run "$recipe/build.py" pack-data "$work/tree" --name data-only \
  --source "$work/data-only" --provenance "$work/pins.json" > "$work/data-only-catalog.json"
inspect "$work/data-only" > "$work/data-only.out"
grep -Fq '| data-only data |' "$work/data-only.out"
test "$(wc -l < "$work/data-only.out")" -eq 3
jq -e --slurpfile pins "$work/pins.json" '.upstream == $pins[0].upstream' \
  "$catalog/receipts/data-only.json" > /dev/null
mkdir "$work/custom-origin"
cp -R "$catalog/." "$work/custom-origin/"
sed 's@^        origin=.*@        origin=https://example.invalid/mirror/pkg/@' \
  "$catalog/packages/mixed" > "$work/custom-origin/packages/mixed"
inspect "$work/custom-origin" > "$work/custom-origin.out"
cmp "$work/valid.out" "$work/custom-origin.out"
printf '%s\n' 'PASS executable, mixed and data-only (including a data-only catalog)'

reject_catalog() {
  local scenario=$1 message=$2
  if inspect "$work/$scenario" > "$work/$scenario.out" 2> "$work/$scenario.err"; then
    printf 'FAIL %s: invalid catalog accepted\n' "$scenario" >&2
    exit 1
  fi
  test ! -s "$work/$scenario.out"
  grep -Fq "$message" "$work/$scenario.err"
  printf 'PASS %s\n' "$scenario"
}

reject_receipt() {
  local scenario=$1 package=$2 edit=$3 message=$4
  local candidate=$work/$scenario
  mkdir "$candidate"
  cp -R "$catalog/." "$candidate/"
  jq "$edit" "$catalog/receipts/$package.json" > "$candidate/receipts/$package.json"
  reject_catalog "$scenario" "$message"
}

reject_receipt missing-executable-digest mixed 'del(.sha256)' 'mixed: invalid or missing sha256'
reject_receipt missing-executable-size mixed 'del(.bytes)' 'mixed: invalid or missing bytes'
reject_receipt absent-executable-pair mixed 'del(.sha256, .bytes)' 'mixed: invalid or missing sha256'
reject_receipt bad-executable-size executable '.bytes += 1' 'executable: byte count mismatch'
reject_receipt malformed-data-digest mixed '.data_sha256 += "\n"' 'mixed: invalid or missing data_sha256'
reject_receipt malformed-executable-digest executable '.sha256 = false' 'executable: invalid or missing sha256'
reject_receipt missing-data-digest mixed 'del(.data_sha256)' 'mixed: invalid or missing data_sha256'
reject_receipt missing-data-size mixed 'del(.data_bytes)' 'mixed: invalid or missing data_bytes'
reject_receipt missing-data-only-pair data-only 'del(.data_sha256, .data_bytes)' 'data-only: invalid or missing data_sha256'
reject_receipt bad-data-size data-only '.data_bytes += 1' 'data-only: byte count mismatch'
reject_receipt null-data-size data-only '.data_bytes = null' 'data-only: invalid or missing data_bytes'

mkdir "$work/wrong-hash"
cp -R "$catalog/." "$work/wrong-hash/"
digest=$(jq -r '.sha256' "$catalog/receipts/executable.json")
printf '\x00asm\x01\x00\x00\x01' > "$work/wrong-hash/artifacts/$digest.wasm"
reject_catalog wrong-hash 'executable: SHA-256 mismatch'

bad_header=$work/wrong-core-header
mkdir "$bad_header"
cp -R "$catalog/." "$bad_header/"
# A valid component header is still the wrong format for a core module.
printf '\x00asm\x0d\x00\x01\x00' > "$bad_header/header.wasm"
bad_digest=$(shasum -a 256 "$bad_header/header.wasm" | awk '{print $1}')
mv "$bad_header/header.wasm" "$bad_header/artifacts/$bad_digest.wasm"
jq --arg digest "$bad_digest" '.sha256 = $digest' "$catalog/receipts/executable.json" \
  > "$bad_header/receipts/executable.json"
sed "s/$digest/$bad_digest/g" "$catalog/packages/executable" > "$bad_header/packages/executable"
reject_catalog wrong-core-header 'executable: expected a core WebAssembly module'
reject_receipt absent-mixed-data-pair mixed 'del(.data_sha256, .data_bytes)' 'mixed: installer payloads disagree with receipt'
reject_receipt absent-mixed-executable mixed 'del(.target, .sha256, .bytes)' 'mixed: installer payloads disagree with receipt'

for suffix in wasm tar.gz; do
  scenario="wrong-download-$suffix"
  mkdir "$work/$scenario"
  cp -R "$catalog/." "$work/$scenario/"
  sed "/curl /s@/artifacts/[0-9a-f]*\\.$suffix\"@/artifacts/$bad_digest.$suffix\"@" \
    "$catalog/packages/mixed" > "$work/$scenario/packages/mixed"
  grep -Fq "/artifacts/$bad_digest.$suffix\"" "$work/$scenario/packages/mixed"
  reject_catalog "$scenario" 'mixed: installer downloads disagree with receipt'
done

printf '%s\n' '{"target":"wasm32-wasip1","data_bytes":42}' > "$work/reserved-pins.json"
if uv run "$recipe/build.py" pack-data "$work/tree" --name reserved \
    --source "$work/reserved-catalog" --provenance "$work/reserved-pins.json" \
    > "$work/reserved-pins.out" 2> "$work/reserved-pins.err"; then
  printf '%s\n' 'FAIL reserved-provenance: pack-data accepted payload fields' >&2
  exit 1
fi
test ! -e "$work/reserved-catalog"
test ! -s "$work/reserved-pins.out"
grep -Fq 'Reserved payload fields in provenance: data_bytes, target' "$work/reserved-pins.err"
printf '%s\n' 'PASS reserved-provenance'
