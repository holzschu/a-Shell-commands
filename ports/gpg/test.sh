#!/bin/bash
set -euo pipefail
umask 077
bin=$(cd "${1:?pass the private installation bin directory}" && pwd)
scratch=$(cd "${2:?pass a short scratch directory}" && pwd)
root=$(mktemp -d "$scratch/keys.XXXXXX")
simulator=${3:-}
export LC_ALL=C
if [[ -z $simulator ]]; then
    export HOME="$root" GNUPGHOME="$root/alice"
fi
unset GPG_AGENT_INFO GPG_TTY
mkdir "$root/alice" "$root/bob" "$root/restored" "$root/protected"
cleanup() {
    if [[ -z $simulator ]]; then
        for ring in alice bob restored protected; do
            "$bin/gpgconf" --homedir "$root/$ring" --kill gpg-agent || return 1
        done
    fi
    rm -rf "${root:?}"
}
trap cleanup EXIT
cd "$root"
run_gpg() {
    local ring=$1
    shift
    local cmd=("$bin/gpg")
    if [[ -n $simulator ]]; then
        cmd=(xcrun simctl spawn "$simulator" "$bin/gpg-worker")
    fi
    local pass=(--passphrase "")
    if [[ $ring == protected ]]; then pass=(--passphrase-file "$root/$passfile"); fi
    "${cmd[@]}" --no-options --homedir "$root/$ring" --batch --disable-dirmngr \
        --pinentry-mode loopback "${pass[@]}" "$@"
}
fingerprint() {
    run_gpg "$1" --with-colons --list-keys "$2" | awk -F: '$1=="fpr" && !seen++ {print $10}'
}

if [[ -n $simulator ]]; then
    xcrun simctl spawn "$simulator" "$bin/gpg-worker" --closed-standard
    xcrun simctl spawn "$simulator" "$bin/gpg-worker" --readonly-output
    run_gpg alice --version 2> returned
    grep -F "worker refused, CLI returned 0, re-entry refused" returned
    echo "PASS host fallback rejected"
else
    run_gpg alice --version
    "$bin/gpg-agent" --version
fi
# Prove the private operation really requires a live agent.
if run_gpg alice --no-autostart --quick-gen-key alice@example.invalid ed25519 sign 1d 2> offline; then
    exit 1
fi
grep -i 'no agent running' offline
run_gpg alice --quick-gen-key alice@example.invalid ed25519 sign 1d
run_gpg bob --quick-gen-key bob@example.invalid ed25519 cert 1d
alice=$(fingerprint alice alice@example.invalid)
bob=$(fingerprint bob bob@example.invalid)
[[ -n $alice && -n $bob && $alice != "$bob" ]]
run_gpg bob --quick-add-key "$bob" cv25519 encr 1d
run_gpg alice --export-secret-keys "$alice" > alice.sec
run_gpg restored --import "$root/alice.sec"
run_gpg alice --export "$alice" > alice.pub
run_gpg bob --import "$root/alice.pub"
run_gpg bob --export "$bob" > bob.pub
run_gpg alice --import "$root/bob.pub"
[[ $(fingerprint alice bob@example.invalid) == "$bob" ]]
[[ $(fingerprint bob alice@example.invalid) == "$alice" ]]
echo 'PASS public key exchange'
printf 'offline test\000payload\n' > data
run_gpg restored --local-user "$alice" --output "$root/data.sig" --detach-sign "$root/data"
run_gpg bob --status-fd 1 --verify "$root/data.sig" "$root/data" > good
grep -F "[GNUPG:] VALIDSIG $alice " good
printf 'altered\n' > altered
if run_gpg bob --status-fd 1 --verify "$root/data.sig" "$root/altered" > bad; then exit 1; fi
grep -F '[GNUPG:] BADSIG ' bad
run_gpg alice --trust-model always --recipient "$bob" --output "$root/data.gpg" --encrypt "$root/data"
if run_gpg alice --status-fd 1 --output "$root/denied" --decrypt "$root/data.gpg" > wrong; then exit 1; fi
grep -F '[GNUPG:] NO_SECKEY ' wrong
test ! -s denied
run_gpg bob --output "$root/recovered" --decrypt "$root/data.gpg"
cmp data recovered
echo 'PASS restored signing key, signature, tamper rejection, wrong-key denial and decryption'
# Flip the final authentication byte without changing the packet length.
perl -0777 -pe 'substr($_, -1) = chr(ord(substr($_, -1)) ^ 1)' data.gpg > damaged.gpg
if run_gpg bob --status-fd 1 --output "$root/untrusted" --decrypt "$root/damaged.gpg" > damaged; then exit 1; fi
grep -F '[GNUPG:] DECRYPTION_FAILED' damaged
echo 'PASS ciphertext tamper rejection'

# No key material or passphrase enters argv or the test log.
openssl rand -hex 32 > pass
openssl rand -hex 32 > wrong-pass
passfile=pass
run_gpg protected --quick-gen-key protected@example.invalid ed25519 sign 1d
if [[ -z $simulator ]]; then
    "$bin/gpgconf" --homedir "$root/protected" --kill gpg-agent
fi
passfile=wrong-pass
if run_gpg protected --output "$root/invalid.sig" --detach-sign "$root/data" 2> invalid; then exit 1; fi
grep -qi 'bad passphrase' invalid
test ! -s invalid.sig
passfile=pass
run_gpg protected --output "$root/valid.sig" --detach-sign "$root/data"
run_gpg protected --verify "$root/valid.sig" "$root/data"
echo 'PASS protected signing and wrong-passphrase rejection'
