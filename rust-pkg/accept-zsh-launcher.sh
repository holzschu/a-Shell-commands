#!/bin/sh
# Run on the build host. Stand in for a-Shell's external wasmkit command.
set -eu
launcher=$(cd "$(dirname "$0")" && pwd)/zsh-launcher.sh
home=$(mktemp -d)
cd "$home"
export HOME=$PWD
unset ZDOTDIR
mkdir -p Documents/bin Documents/share/zsh/functions
export PATH="$PWD/Documents/bin:$PATH"
export original_path="$PATH"
cat > Documents/bin/wasmkit <<'SH'
#!/bin/sh
set -eu
test "$1" = "$HOME/Documents/bin/$expected"
test "$2" = "two words"
test "${ZDOTDIR-unset}" = "$expected_rc"
test "${FPATH%%:*}" = "$HOME/Documents/share/zsh/functions"
test "$PATH" = "$original_path"
SH
chmod +x Documents/bin/wasmkit
touch Documents/bin/zsh.wasm Documents/.zshrc
expected=zsh.wasm expected_rc="$HOME/Documents" sh "$launcher" 'two words'
touch Documents/bin/zsh.wasm3
ZDOTDIR="$HOME/custom" expected=zsh.wasm3 expected_rc="$HOME/custom" sh "$launcher" 'two words'
touch .zshenv
expected=zsh.wasm3 expected_rc=unset sh "$launcher" 'two words'
