#!/bin/sh
# Run in a fresh directory with Bash 5.3 from this recipe.
set -eu
home=$(mktemp -d)
cd "$home"
export HOME=$PWD
mkdir -p 'project dir' Documents
export ASHELL_BASH_BOOKMARKS="~project: $PWD/project dir
~two words: $PWD/project dir
~group: $PWD/Documents"
"$@" -c '
    cd ~project && [[ $PWD == "$HOME/project dir" ]] || exit 1
    jump group && [[ $PWD == "$HOME/Documents" ]] || exit 2
    jump "two words" && [[ $PWD == "$HOME/project dir" ]] || exit 3
    if jump missing 2>/dev/null; then exit 4; fi
    [[ $PWD == "$HOME/project dir" && ~+ == "$PWD" ]] || exit 5
'
printf '%s\n' 'export MARKER=documents' > Documents/.bashrc
"$@" -ic '[[ $MARKER == documents ]]'
"$@" --norc -ic '[[ -z ${MARKER-} ]]'
printf '%s\n' 'export MARKER=home' > .bashrc
"$@" -ic '[[ $MARKER == home ]]'
