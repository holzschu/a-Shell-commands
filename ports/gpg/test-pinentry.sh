#!/usr/bin/env bash
# Talk to the packaged helper over Assuan and verify that it rejects a nonterminal.
set -euo pipefail
runner=${1:?pass the absolute path to the WasmKitCommand test Runner}
catalog=${2:?pass the absolute path to the catalog}
[[ $runner == /* && -x $runner && $catalog == /* ]]
root=$(mktemp -d "${TMPDIR:-/tmp}/pinentry-test.XXXXXXXX")
trap 'cd /; rm -rf "${root:?}"' EXIT
cd "$root"
mkdir -p cwd/home/Documents/bin
export HOME=/home
unset GNUPGHOME GPG_TTY
helper=$catalog/pinentry-tty.wasm
export ASHELL_PINENTRY_FD=0
printf 'sentinel\n' > cwd/untrusted
printf 'OPTION ttyname=./untrusted\nGETPIN\nGETINFO version\nBYE\n' | "$runner" "$helper" > reply
grep -Fx 'D 1.3.3' reply
# A successful greeting and OPTION must be followed by a GETPIN error.
awk '/^OK/ { ok++ } /^ERR / { if (ok == 2) refused = 1 } END { exit !refused }' reply
printf 'sentinel\n' | cmp - cwd/untrusted
grep -q '^OK closing' reply
echo 'PASS pinentry Assuan handshake and refusal without a terminal'
