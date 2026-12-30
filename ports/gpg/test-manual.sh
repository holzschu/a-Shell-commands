#!/bin/sh
# Run in a fresh test directory in a-Shell. Pass the absolute catalog path.
set -eu
catalog=${1:?pass the path to the build output}
mkdir manual-test
mkdir -p manual-test/Documents/bin
cd manual-test
export HOME=$PWD
export GNUPGHOME="$HOME/Documents/.gnupg"
cd Documents
mkdir -m 700 .gnupg
cp "$catalog/gpg.wasm" .
printf '%s\n' sample > 'file name'
# A shell launcher cannot stand in for the agent module.
printf '%s\n' '#!/bin/sh' 'exit 1' > bin/gpg-agent
chmod +x bin/gpg-agent
if wasmkit ./gpg.wasm --batch -o missing.gpg -c 'file name' 2>missing.log; then
    exit 1
fi
[ "$(grep -Fc 'Documents/bin/gpg-agent.wasm3' missing.log)" = 1 ] || exit 1
if grep -Fq -e 'IPC connect call failed' -e 'package\n' missing.log; then
    exit 1
fi
mkdir -p share/gpg
cp "$catalog/share/gpg/gpg-agent.wasm" share/gpg/
cp "$catalog/share/gpg/pinentry-tty.wasm" share/gpg/
printf '%s\n' 'disposable test phrase' > phrase
wasmkit ./gpg.wasm --batch --pinentry-mode loopback --passphrase-fd 0 -c 'file name' < phrase
wasmkit ./gpg.wasm --batch --pinentry-mode loopback --passphrase-fd 0 -o recovered -d 'file name.gpg' < phrase
before=$(sha256 'file name')
after=$(sha256 recovered)
[ -n "$before" ] && [ "${before##* }" = "${after##* }" ] || exit 1
echo 'PASS manual GnuPG installation'
