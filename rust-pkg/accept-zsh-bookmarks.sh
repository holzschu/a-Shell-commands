#!/bin/sh
# Run in a-Shell with an existing user bookmark, e.g. dash accept-zsh-bookmarks.sh project
set -eu
launcher=$HOME/Documents/bin/zsh
for name in shortcuts cloud "$@"; do
    entry=$(showmarks "$name")
    case $entry in
        "~$name: /"*) dir=${entry#*: } ;;
        *) echo "Missing bookmark: $name" >&2; exit 1 ;;
    esac
    dash "$launcher" -f -c '
        jump "$1" || exit 1
        [[ $PWD == "$2" ]] || exit 1
        case $1 in
            shortcuts) [[ ~shortcuts == "$2" ]] || exit 1 ;;
            cloud) [[ ~cloud == "$2" ]] || exit 1 ;;
        esac
        jump __ashell_no_such_bookmark__ 2>/dev/null && exit 1
        [[ $PWD == "$2" ]]
    ' zsh "$name" "$dir"
done
echo 'PASS Zsh bookmarks'
