#!/usr/bin/env bash
# Check the WASI client's warnings against an empty, confined keyring.
set -euo pipefail
export LC_ALL=C
unset GPG_AGENT_INFO GPG_TTY
umask 077

runner=${1:?pass the absolute path to the WasmKitCommand test Runner}
image=${2:?pass the absolute path to gpg.wasm}
[[ $runner == /* && -x $runner && $image == /* && -f $image ]]
root=$(mktemp -d "${TMPDIR:-/tmp}/gpg-homedir.XXXXXXXX")
[[ $root == /* ]]
trap 'cd /; rm -rf "${root:?}"' EXIT
cd "$root"
# The worker test Runner opens cwd as the guest root.
mkdir -p cwd/unsafe cwd/rings/bad
unset GNUPGHOME
export HOME=/host-only
if "$runner" "$image" --batch --no-autostart --list-keys > stdout 2> stderr; then
    echo "Unexpected success with an inaccessible home" >&2
    exit 1
fi
grep -Fq "can't create directory '/host-only/.gnupg'" stderr
[[ ! -e cwd/.gnupg ]]
mkdir -p cwd/home/Documents
export HOME=/home
"$runner" "$image" --batch --no-autostart --list-keys > stdout 2> stderr
[[ -f cwd/home/.gnupg/pubring.kbx && -f cwd/home/.gnupg/trustdb.gpg ]]
GNUPGHOME="$HOME/Documents/.gnupg" "$runner" "$image" --batch --no-autostart --list-keys > stdout 2> stderr
[[ -f cwd/home/Documents/.gnupg/pubring.kbx && -f cwd/home/Documents/.gnupg/trustdb.gpg ]]
[[ ! -e cwd/.gnupg ]]
printf 'PASS default and explicit homes under the guest root\n'

check_home() {
    local home=$1 mode=$2 expected=$3
    chmod "$mode" "cwd$home"
    if ! "$runner" "$image" --homedir "$home" --no-options --batch --no-autostart --list-keys > stdout 2> stderr; then
        tail -n 20 stderr >&2
        return 1
    fi
    if grep -Fq 'unsafe ownership on homedir' stderr; then
        printf 'FAIL %s (%s): unexpected owner warning\n' "$home" "$mode" >&2
        return 1
    fi
    local actual=quiet
    if grep -Fq 'unsafe permissions on homedir' stderr; then actual=warn; fi
    if [[ $actual != "$expected" ]]; then
        printf 'FAIL %s (%s): expected %s, got %s\n' "$home" "$mode" "$expected" "$actual" >&2
        return 1
    fi
    printf 'PASS %s (%s): %s\n' "$home" "$mode" "$actual"
}

check_home /rings/bad 0755 warn
check_home /./unsafe 0755 warn
check_home /unsafe 0755 warn
check_home /unsafe 0700 quiet
