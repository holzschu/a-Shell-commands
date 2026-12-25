#!/bin/sh
# Run in a fresh a-Shell test directory with only the gpg package installed.
# Use a public test phrase at all three prompts. Never pipe it to the client.
set -eu
mkdir -m 700 keys
printf '%s\n' 'Pinentry round trip' > keys/sample
gpg --no-options --homedir "$PWD/keys" -c keys/sample
gpg --no-options --homedir "$PWD/keys" -o keys/recovered -d keys/sample.gpg
before=$(sha256 keys/sample)
after=$(sha256 keys/recovered)
[ -n "$before" ] && [ "${before##* }" = "${after##* }" ] || exit 1
echo 'PASS interactive encryption and decryption'
