#!/bin/sh
# Run with dash in a-Shell after installing zsh. Leave existing bookmarks alone.
set -eu
launcher=$HOME/Documents/bin/zsh
expected=~cloud
unset cloud
case $expected in
    /*) dash "$launcher" -f -c '[[ ~cloud == "$1" ]]' zsh "$expected" ;;
    *)  dash "$launcher" -f -c '[[ -z ${cloud+x} ]]' ;;
esac
cloud=$HOME/Documents
export cloud
dash "$launcher" -f -c '[[ ~cloud == "$HOME/Documents" ]]'
echo 'PASS Zsh cloud bookmark'
