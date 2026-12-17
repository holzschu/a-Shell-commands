#!/bin/sh
# Run in a disposable a-Shell Mini library with no gnu-env installation.
set -eu

[ "$#" -eq 2 ] || exit 64
export PKG_SERVER="$1" PKG_ASSET_SERVER="$2"
bin="$HOME/Documents/bin"
receipt="$HOME/Documents/.pkg/gnu-env"
expected=996c0998d5501dd9a3be858177753c8ac74fa412ccdd82b494a8de7e998d879a
trap 'status=$?; printf "%s\n" "$status" > result.tmp; mv result.tmp result' 0

absent() {
    for path in "$receipt" "$bin/gnu-env" "$bin/gnu-env.wasm"; do
        [ ! -e "$path" ] && [ ! -L "$path" ] || return 1
    done
}

absent
dash "$APPDIR/bin/pkg" install gnu-env > install.out 2> install.err
test -f "$receipt"
test -x "$bin/gnu-env"
digest=$(sha256 "$bin/gnu-env.wasm")
printf '%s\n' "${digest##* }" > installed.sha256
grep -qx "$expected" installed.sha256
# The installed launcher expands its own arguments at invocation time.
# shellcheck disable=SC2016
printf '%s\n' '#!/bin/sh' 'wasm "$HOME/Documents/bin/gnu-env.wasm" "$@"' > expected-launcher
diff expected-launcher "$bin/gnu-env"

status=0
# shellcheck disable=SC2016
"$bin/gnu-env" PROCESS_PROBE=present dash -c \
    'test "$PROCESS_PROBE" = present || exit 99; echo process-worker-ok; exit 7' \
    > env.out 2> env.err || status=$?
printf '%s\n' "$status" > env.status
[ "$status" = 7 ]
printf 'process-worker-ok\n' > expected-out
diff expected-out env.out
[ ! -s env.err ]
dash "$APPDIR/bin/pkg" remove gnu-env > remove.out 2> remove.err
absent
