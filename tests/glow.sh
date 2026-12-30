#!/bin/sh
# Exercise the installer and run the installed wrapper in Bash with one process slot.
set -eu
fixture=$(mktemp -d)
trap 'rm -rf "${fixture:?}"' EXIT
export HOME="$fixture" PATH="$fixture/tools:$PATH"
mkdir -p "$fixture/tools" "$HOME/Documents/bin"
cat > "$fixture/tools/curl" <<'SH'
#!/bin/sh
while [ "$1" != -o ]; do shift; done
mkdir -p "$(dirname "$2")"
printf 'fixture\n' > "$2"
SH
cat > "$fixture/tools/uname" <<'SH'
#!/bin/sh
echo "$DARWIN"
SH
printf '%s\n' '#!/bin/sh' 'exit 0' > "$fixture/tools/mandocdb"
cat > "$fixture/tools/wasmkit" <<'SH'
#!/bin/sh
set -eu
[ "$1" = "$HOME/Documents/bin/glow.wasm" ] || exit 1
shift
case $# in
    0) cat; exit 0 ;;
    1)
        if [ "$1" = --version ]; then echo version; exit 0; fi
        [ "$1" = "$HOME/file name.md" ] || exit 1
        cat
        exit 23 ;;
    2) [ "$1" = "two words.md" ] && [ "$2" = "" ] || exit 1 ;;
    *) exit 1 ;;
esac
echo "$$"
exit 23
SH
chmod +x "$fixture/tools/"*
wrapper="$HOME/Documents/bin/glow"
DARWIN=23.0 sh packages/glow
[ "$(cat "$wrapper")" = fixture ] && [ ! -e "$wrapper.wasm" ] || exit 1
DARWIN=24.0 sh packages/glow
[ -x "$wrapper" ]
bash "$wrapper" 'two words.md' '' > "$fixture/pid" &
pid=$!
status=0
wait "$pid" || status=$?
[ "$status" -eq 23 ]
[ "$(cat "$fixture/pid")" = "$pid" ] || { echo "glow started another process" >&2; exit 1; }
echo markdown > "$HOME/file name.md"
for shell in bash dash; do
    status=0
    "$shell" "$wrapper" "$HOME/file name.md" </dev/null > "$fixture/out" || status=$?
    [ "$status" -eq 23 ]
    echo piped > "$fixture/expected"
    status=0
    echo piped | "$shell" "$wrapper" "$HOME/file name.md" > "$fixture/out" || status=$?
    [ "$status" -eq 23 ]
    cmp "$fixture/expected" "$fixture/out"
    [ "$(echo piped | "$shell" "$wrapper")" = piped ]
    [ "$("$shell" "$wrapper" --version </dev/null)" = version ]
done
echo "PASS glow installer, process reuse, arguments, file input, pipe and status"
