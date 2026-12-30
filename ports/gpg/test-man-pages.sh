#!/bin/sh
# Check the catalog before copying its pages to the public pkg repository.
set -eu
catalog=${1:?pass the build output directory}
for name in gpg gpg-agent; do
    page="$catalog/man/man1/$name.1"
    test -s "$page"
    mandoc -Tascii "$page" | col -b | grep -F 'GnuPG 2.5.24' | grep -Fq "$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')(1)"
done
