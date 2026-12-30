#!/bin/sh
# Exercise the launcher written by pkg without a network or a smart card.
set -eu
fixture=$(mktemp -d)
trap 'rm -rf "${fixture:?}"' EXIT
export HOME="$fixture" APPDIR="$fixture/App Bundle" APPVERSION=2.5.2 PATH="$fixture/tools:$PATH"
mkdir -p "$fixture/tools" "$APPDIR/bin"
cat > "$fixture/tools/curl" <<'SH'
#!/bin/sh
set -eu
while [ "$1" != -o ]; do shift; done
mkdir -p "$(dirname "$2")"
printf 'fixture\n' > "$2"
SH
printf '%s\n' '#!/bin/sh' 'echo 26.0.0' > "$fixture/tools/uname"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$fixture/tools/mandocdb"
printf '%s\n' '#!/bin/sh' 'exec shasum -a 256 "$@"' > "$fixture/tools/sha256"
cat > "$fixture/tools/wasmkit" <<'SH'
#!/bin/sh
test "$1" = "$HOME/Documents/bin/gpg.wasm" || exit 1
shift
printf '<%s>\n' "$@"
SH
chmod +x "$fixture/tools/"*
sh packages/gpg
gpg="$HOME/Documents/bin/gpg"
test "$("$gpg" --card-status)" = '<--card-status>'
cat > "$APPDIR/bin/openpgp-card-status" <<'SH'
#!/bin/sh
test "$#" = 0 || exit 1
echo 'card reader'
exit "${CARD_EXIT:-0}"
SH
chmod +x "$APPDIR/bin/openpgp-card-status"
test "$("$gpg" --card-status)" = 'card reader'
status=0
CARD_EXIT=7 "$gpg" --card-status >/dev/null || status=$?
test "$status" = 7
test "$("$gpg" --with-colons --card-status)" = "$(printf '<--with-colons>\n<--card-status>')"
test "$("$gpg" --sign 'file name')" = "$(printf '<--sign>\n<file name>')"
echo 'PASS gpg card status launcher'
