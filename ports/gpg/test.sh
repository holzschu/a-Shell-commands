#!/usr/bin/env bash
# Exercise the installed command with isolated keyrings and no real key material.
set -euo pipefail
umask 077
export LC_ALL=C
cmd=${1:?pass the absolute path to the installed gpg launcher}
[[ $cmd == /* && -x $cmd ]]
unset GPG_AGENT_INFO GPG_TTY
root=$(mktemp -d "$PWD/gnupg-test.XXXXXXXX")
trap 'rm -rf "${root:?}"' EXIT
cd "$root"
mkdir alice bob restored protected
run_gpg() {
    local ring=$1
    shift
    local pass=(--passphrase "")
    if [[ $ring == protected ]]; then pass=(--passphrase-file "$passfile"); fi
    "$cmd" --no-options --homedir "$ring" --batch --disable-dirmngr \
        --pinentry-mode loopback "${pass[@]}" "$@"
}
fingerprint() {
    run_gpg "$1" --with-colons --list-keys "$2" | awk -F: '$1=="fpr" && !seen++ {print $10}'
}

run_gpg alice --version
# Check homedir metadata through the client with an empty keyring and no agent.
mkdir -m 0700 permissions
run_gpg permissions --list-keys --no-autostart > /dev/null 2> private-home
if grep -E 'unsafe (permissions|ownership)' private-home; then exit 1; fi
chmod 0755 permissions
run_gpg permissions --list-keys --no-autostart > /dev/null 2> public-home
grep -F 'unsafe permissions' public-home
if grep -F 'unsafe ownership' public-home; then exit 1; fi
echo 'PASS homedir mode warning without an ownership warning'

# Prove the private operation really requires a live agent.
if run_gpg alice --no-autostart --quick-gen-key alice@example.invalid ed25519 sign 1d 2> offline; then
    exit 1
fi
grep -i 'no agent running' offline
# Start with excessive permissions so a stubbed chmod cannot pass.
mkdir alice/private-keys-v1.d
chmod 0755 alice/private-keys-v1.d
run_gpg alice --quick-gen-key alice@example.invalid ed25519 sign 1d
test "$(perl -e 'printf "%o", (stat $ARGV[0])[2] & 0777' alice/private-keys-v1.d)" = 700
run_gpg bob --quick-gen-key bob@example.invalid ed25519 cert 1d
alice=$(fingerprint alice alice@example.invalid)
bob=$(fingerprint bob bob@example.invalid)
[[ -n $alice && -n $bob && $alice != "$bob" ]]
run_gpg bob --quick-add-key "$bob" cv25519 encr 1d
run_gpg alice --export-secret-keys "$alice" > alice.sec
run_gpg restored --import "alice.sec"
run_gpg alice --export "$alice" > alice.pub
run_gpg bob --import "alice.pub"
run_gpg bob --export "$bob" > bob.pub
run_gpg alice --import "bob.pub"
[[ $(fingerprint alice bob@example.invalid) == "$bob" ]]
[[ $(fingerprint bob alice@example.invalid) == "$alice" ]]
echo 'PASS public key exchange'
printf 'offline test\000payload\n' > data
run_gpg restored --local-user "$alice" --output "data.sig" --detach-sign "data"
run_gpg bob --status-fd 1 --verify "data.sig" "data" > good
grep -F "[GNUPG:] VALIDSIG $alice " good
printf 'altered\n' > altered
if run_gpg bob --status-fd 1 --verify "data.sig" "altered" > bad; then exit 1; fi
grep -F '[GNUPG:] BADSIG ' bad
run_gpg alice --trust-model always --recipient "$bob" --output "data.gpg" --encrypt "data"
if run_gpg alice --status-fd 1 --output "denied" --decrypt "data.gpg" > wrong; then exit 1; fi
grep -F '[GNUPG:] NO_SECKEY ' wrong
test ! -s denied
run_gpg bob --output "recovered" --decrypt "data.gpg"
cmp data recovered
echo 'PASS restored signing key, signature, tamper rejection, wrong-key denial and decryption'
# Flip the final authentication byte without changing the packet length.
perl -0777 -pe 'substr($_, -1) = chr(ord(substr($_, -1)) ^ 1)' data.gpg > damaged.gpg
if run_gpg bob --status-fd 1 --output "untrusted" --decrypt "damaged.gpg" > damaged; then exit 1; fi
grep -F '[GNUPG:] DECRYPTION_FAILED' damaged
echo 'PASS ciphertext tamper rejection'

# No key material or passphrase enters argv or the test log.
openssl rand -hex 32 > pass
openssl rand -hex 32 > wrong-pass
sym=("$cmd" --no-options --homedir protected --batch --pinentry-mode loopback --passphrase-fd 0)
"${sym[@]}" --output symmetric.gpg --symmetric data < pass
"${sym[@]}" --output decrypted --decrypt symmetric.gpg < pass
cmp data decrypted
echo 'PASS symmetric encryption and decryption with loopback input'

passfile=pass
run_gpg protected --quick-gen-key protected@example.invalid ed25519 sign 1d
passfile=wrong-pass
if run_gpg protected --output "invalid.sig" --detach-sign "data" 2> invalid; then exit 1; fi
grep -qi 'bad passphrase' invalid
test ! -s invalid.sig
passfile=pass
run_gpg protected --output "valid.sig" --detach-sign "data"
run_gpg protected --verify "valid.sig" "data"
echo 'PASS protected signing and wrong-passphrase rejection'
