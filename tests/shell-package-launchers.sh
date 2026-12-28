#!/bin/sh
# Run from the repository root. Only downloads and app commands are external.
set -eu
fixture=$(mktemp -d)
trap 'rm -rf "${fixture:?}"' EXIT
export HOME="$fixture" PATH="$fixture/tools:$PATH"
mkdir "$fixture/tools"
cat > "$fixture/tools/curl" <<'SH'
#!/bin/sh
set -eu
if [ "${FAIL_RECEIPT:-0}" = 1 ]; then
    case "$2" in */uninstall/bat) exit 1 ;; esac
fi
url=$2
while [ "$1" != -o ]; do shift; done
mkdir -p "$(dirname "$2")"
if [ "${FAIL_DOWNLOAD:-0}" = 1 ]; then exit 1; fi
case "$url" in
    */uninstall/sd) cp uninstall/sd "$2"; exit ;;
    */sd.1) if [ "${FAIL_MANUAL:-0}" = 1 ]; then exit 1; fi ;;
esac
printf 'module\n' > "$2"
SH
printf '%s\n' '#!/bin/sh' 'echo "$DARWIN"' > "$fixture/tools/uname"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$fixture/tools/mandocdb"
cat > "$fixture/tools/wasmkit" <<'SH'
#!/bin/sh
set -eu
test "$1" = "$HOME/Documents/bin/$NAME.wasm3"
test "$#" = 3
test "$2" = "two words"
test "$3" = ""
cat
exit 23
SH
chmod +x "$fixture/tools/"*
cat > "$fixture/tools/ln" <<'SH'
#!/bin/sh
case "$2" in
    */.sd-launcher.*) [ "$FAIL_LINK" != marker ] || exit 1 ;;
    */bin/sd) [ "$FAIL_LINK" != command ] || exit 1 ;;
esac
exec /bin/ln "$@"
SH
chmod +x "$fixture/tools/ln"
for part in marker command; do
    if DARWIN=25.0 FAIL_LINK=$part sh packages/sd; then exit 1; fi
    test ! -e "$HOME/Documents/.pkg/sd"
    test ! -e "$HOME/Documents/.pkg/.sd-launcher.1"
    test ! -e "$HOME/Documents/bin/sd"
    test ! -e "$HOME/Documents/bin/sd.wasm3"
    test ! -e "$HOME/Library/man/man1/sd.1"
done
rm "$fixture/tools/ln"
for name in rg bat sd; do
    wrapper="$HOME/Documents/bin/$name"
    DARWIN=24.0 sh "packages/$name"
    test -x "$wrapper.wasm3"
    test ! -e "$wrapper"
    DARWIN=25.0 sh "packages/$name"
    test -x "$wrapper"
    if FAIL_DOWNLOAD=1 DARWIN=25.0 sh "packages/$name"; then exit 1; fi
    test -x "$wrapper"
    if [ "$name" != rg ]; then
        rm "$wrapper"
        DARWIN=25.0 sh "packages/$name"
        test -x "$wrapper"
    fi
    if [ "$name" = bat ]; then cp "$wrapper" "$fixture/original"; fi
    status=0
    echo input | NAME="$name" "$wrapper" "two words" "" > "$fixture/result" || status=$?
    test "$status" = 23
    grep -Fxq input "$fixture/result"
    if [ "$name" = sd ]; then sh "$HOME/Documents/.pkg/sd"; else sh "uninstall/$name"; fi
    test ! -e "$wrapper"
    test ! -e "$wrapper.wasm3"
    if [ "$name" != rg ]; then
        echo custom > "$wrapper"
        DARWIN=25.0 sh "packages/$name"
        if [ "$name" = sd ]; then sh "$HOME/Documents/.pkg/sd"; else sh "uninstall/$name"; fi
        grep -qx custom "$wrapper"
        rm "$wrapper"
    fi
done
cat > "$fixture/tools/chmod" <<'SH'
#!/bin/sh
if [ "$1" = 755 ]; then exit 1; fi
exec /bin/chmod "$@"
SH
/bin/chmod +x "$fixture/tools/chmod"
if DARWIN=25.0 sh packages/bat; then exit 1; fi
test ! -e "$HOME/Documents/bin/bat"
rm "$fixture/tools/chmod"
DARWIN=25.0 sh packages/bat
test -x "$HOME/Documents/bin/bat"
sh uninstall/bat
cp "$fixture/original" "$HOME/Documents/bin/bat"
DARWIN=25.0 sh packages/bat
sh uninstall/bat
cmp "$fixture/original" "$HOME/Documents/bin/bat"
rm "$HOME/Documents/bin/bat"
DARWIN=25.0 sh packages/bat
cp "$fixture/original" "$fixture/replacement"
mv "$fixture/replacement" "$HOME/Documents/bin/bat"
sh uninstall/bat
cmp "$fixture/original" "$HOME/Documents/bin/bat"
echo keep > "$fixture/command"
ln -s "$fixture" "$HOME/Documents/bin/rg"
DARWIN=25.0 sh packages/rg
grep -qx keep "$fixture/command"
test -f "$HOME/Documents/bin/rg"
rm "$HOME/Documents/bin/bat"
cp "$fixture/original" "$HOME/Documents/bin/.bat-pkg-launcher"
marker="$HOME/Documents/.pkg/.bat-launcher"
rm -f "$HOME/Documents/.pkg/bat"
echo private > "$marker"
echo saved > "$HOME/Documents/bin/bat.wasm3"
if DARWIN=25.0 sh packages/bat; then exit 1; fi
grep -qx saved "$HOME/Documents/bin/bat.wasm3"
grep -qx private "$marker"
rm "$marker"
cp "$fixture/original" "$HOME/Documents/bin/bat"
DARWIN=25.0 sh packages/bat
sh uninstall/bat
cmp "$fixture/original" "$HOME/Documents/bin/.bat-pkg-launcher"
rm "$HOME/Documents/bin/bat"
DARWIN=25.0 sh packages/bat
echo edited > "$HOME/Documents/bin/bat"
sh uninstall/bat
grep -qx edited "$HOME/Documents/bin/bat"
rm "$HOME/Documents/bin/bat"
DARWIN=25.0 sh packages/bat
test -x "$HOME/Documents/bin/bat"
echo >> "$HOME/Documents/bin/bat"
sh uninstall/bat
test -e "$HOME/Documents/bin/bat"
rm "$HOME/Documents/bin/bat"
DARWIN=25.0 sh packages/bat
echo edited > "$HOME/Documents/bin/bat"
rm "$HOME/Documents/bin/bat"
sh uninstall/bat
DARWIN=25.0 sh packages/bat
test -x "$HOME/Documents/bin/bat"
echo edited > "$HOME/Documents/bin/bat"
echo replacement > "$fixture/other"
mv "$fixture/other" "$HOME/Documents/bin/bat"
sh uninstall/bat
grep -qx replacement "$HOME/Documents/bin/bat"
rm "$HOME/Documents/bin/bat"
DARWIN=25.0 sh packages/bat
test -x "$HOME/Documents/bin/bat"
chmod 000 "$HOME/Documents/bin/bat"
rm "$HOME/Documents/bin/bat"
sh uninstall/bat
DARWIN=25.0 sh packages/bat
test -x "$HOME/Documents/bin/bat"
chmod -x "$HOME/Documents/bin/bat"
rm "$HOME/Documents/bin/bat"
DARWIN=25.0 sh packages/bat
test -x "$HOME/Documents/bin/bat"
sh uninstall/bat
rm -f "$HOME/Documents/.pkg/bat"
if DARWIN=25.0 FAIL_RECEIPT=1 sh packages/bat; then exit 1; fi
test ! -e "$HOME/Documents/bin/bat"
test ! -e "$marker"
DARWIN=25.0 sh packages/bat
test -x "$HOME/Documents/bin/bat"
chmod 000 "$HOME/Documents/bin/bat"
rm "$HOME/Documents/bin/bat"
DARWIN=25.0 sh packages/bat
test -x "$HOME/Documents/bin/bat"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$fixture/tools/mandocdb"
DARWIN=25.0 sh packages/bat
test -x "$HOME/Documents/bin/bat"

printf "%s\n" "#!/bin/sh" "exit 0" > "$fixture/tools/mandocdb"
DARWIN=25.0 sh packages/sd
echo edited > "$HOME/Documents/bin/sd"
sh "$HOME/Documents/.pkg/sd"
grep -qx edited "$HOME/Documents/bin/sd"
rm "$HOME/Documents/bin/sd"
DARWIN=25.0 sh packages/sd
test -x "$HOME/Documents/bin/sd"
sh "$HOME/Documents/.pkg/sd"

echo keep > "$fixture/manual"
ln -s "$fixture/manual" "$HOME/Library/man/man1/sd.1"
DARWIN=25.0 sh packages/sd
grep -qx keep "$fixture/manual"
sh "$HOME/Documents/.pkg/sd"

# Editing and deleting the launcher without uninstall must be repairable.
DARWIN=25.0 sh packages/sd
echo changed > "$HOME/Documents/bin/sd"
rm "$HOME/Documents/bin/sd"
DARWIN=25.0 sh packages/sd
test -x "$HOME/Documents/bin/sd"
sh "$HOME/Documents/.pkg/sd"
test ! -e "$HOME/Documents/bin/sd"

# A byte-identical marker beside a custom command doesn't prove ownership.
marker="$HOME/Documents/.pkg/.sd-launcher.1"
printf '%s\n' '#!/bin/sh' 'exec wasmkit "$HOME/Documents/bin/sd.wasm3" "$@"' > "$marker"
cp "$marker" "$fixture/expected-marker"
echo custom > "$HOME/Documents/bin/sd"
DARWIN=25.0 sh packages/sd
sh "$HOME/Documents/.pkg/sd"
cmp "$marker" "$fixture/expected-marker"
grep -qx custom "$HOME/Documents/bin/sd"
rm "$HOME/Documents/bin/sd"
DARWIN=25.0 sh packages/sd
test -x "$HOME/Documents/bin/sd"
sh "$HOME/Documents/.pkg/sd"
cmp "$marker" "$fixture/expected-marker"

echo mine > "$HOME/Documents/bin/sd"
ln "$HOME/Documents/bin/sd" "$HOME/Documents/.pkg/.sd-launcher.1.backup"
DARWIN=25.0 sh packages/sd
sh "$HOME/Documents/.pkg/sd"
test -f "$HOME/Documents/.pkg/.sd-launcher.1.backup"
rm "$HOME/Documents/.pkg/sd"
echo keep > "$HOME/Library/man/man1/sd.1"
if DARWIN=25.0 FAIL_MANUAL=1 sh packages/sd; then exit 1; fi
test ! -e "$HOME/Documents/.pkg/sd"
grep -qx keep "$HOME/Library/man/man1/sd.1"
