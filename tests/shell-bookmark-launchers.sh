#!/bin/sh
# Use the shipped launchers. Only the two external a-Shell commands are fixtures.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
home=$(mktemp -d)
trap 'rm -rf "${home:?}"' EXIT
export HOME=$home PATH="$home/Documents/bin:$PATH"
unset ASHELL_ZSH_ENGINE
mkdir -p "$HOME/Documents/bin" "$HOME/Documents/.pkg"
cd "$HOME/Documents/bin"
cat > showmarks <<'SH'
#!/bin/sh
echo '~cloud: /Cloud dir'
SH
cat > wasmkit <<'SH'
#!/bin/sh
set -eu
test "$1" = "$HOME/Documents/bin/$expected"
test "$2" = 'two words'
test "$3" = ''
case "$1" in
    */bash.*) test "$ASHELL_BASH_BOOKMARKS" = '~cloud: /Cloud dir' ;;
    */zsh.*) test "$ASHELL_ZSH_BOOKMARKS" = '~cloud: /Cloud dir' ;;
esac
SH
chmod +x showmarks wasmkit
for name in bash zsh; do
    launcher="$root/rust-pkg/$name-launcher.sh"
    touch -t 202501010000 "$name.wasm3"
    expected="$name.wasm3" sh "$launcher" 'two words' ''
    touch -t 202501020000 "$name.wasm"
    expected="$name.wasm" sh "$launcher" 'two words' ''
    touch "$HOME/Documents/.pkg/$name"
    expected="$name.wasm3" sh "$launcher" 'two words' ''
    rm "$HOME/Documents/.pkg/$name"
    touch -r "$name.wasm" "$name.wasm3"
    expected="$name.wasm3" sh "$launcher" 'two words' ''
    rm "$name.wasm3"
    expected="$name.wasm" sh "$launcher" 'two words' ''
done
