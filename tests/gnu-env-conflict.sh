#!/bin/sh
# Run from the catalogue root with an absolute path to the pinned guest.
set -eu
[ "$#" -eq 1 ] || exit 64
guest=$1
fixture=$(mktemp -d)
trap 'rm -f "$fixture/bin/curl" "$fixture/home/Documents/bin/gnu-env" "$fixture/home/Documents/bin/gnu-env.wasm" "$fixture/home/Documents/.pkg/gnu-env"; rmdir "$fixture/bin" "$fixture/home/Documents/bin" "$fixture/home/Documents/.pkg" "$fixture/home/Documents" "$fixture/home/tmp" "$fixture/home" "$fixture"' 0
mkdir -p "$fixture/bin" "$fixture/home/Documents/bin" "$fixture/home/Documents/.pkg" "$fixture/home/tmp"
export HOME="$fixture/home" GNU_ENV_TEST_GUEST="$guest"
export PKG_SERVER=https://catalog.invalid PKG_ASSET_SERVER=https://assets.invalid
cat > "$fixture/bin/curl" <<'SH'
#!/bin/sh
set -eu
[ "$#" -eq 4 ] && [ "$3" = -o ]
case $2 in
    https://assets.invalid/gnu-env.wasm) cp "$GNU_ENV_TEST_GUEST" "$4" ;;
    https://catalog.invalid/uninstall/gnu-env)
        printf '#!/bin/sh\n' > "$4"
        printf '%s\n' unrelated > "$HOME/Documents/bin/gnu-env" ;;
    *) exit 64 ;;
esac
SH
chmod +x "$fixture/bin/curl"
if PATH="$fixture/bin:$PATH" sh ./packages/gnu-env; then
    printf '%s\n' 'The installer accepted a conflicting launcher.' >&2
    exit 1
fi
[ "$(cat "$HOME/Documents/bin/gnu-env")" = unrelated ]
[ ! -e "$HOME/Documents/bin/gnu-env.wasm" ]
[ ! -e "$HOME/Documents/.pkg/gnu-env" ]
printf '%s\n' 'Late conflict left the existing launcher unchanged and no partial installation.'
