#!/usr/bin/env bash
# Exercise the GnuPG build entry point as far as the WASI spawn source.
set -euo pipefail
unset CDPATH
repo=$(cd "$(dirname "$0")/.." && pwd)
cache=${1:?usage: gpg-build.sh SOURCE_CACHE NEW_TEST_DIRECTORY}
work=${2:?missing new test directory}
mkdir "$work"
work=$(cd "$work" && pwd)
export MAKE
MAKE=$(command -v make)
mkdir "$work/bin"
cat > "$work/bin/make" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Use the real make rules, but replace the library install with one object.
case "$1:$2:${*: -1}" in
    -C:libgpg-error-*/src:generated)
        exec "$MAKE" "$@"
        ;;
    -C:libgpg-error-*/src:install-data)
        "$MAKE" -C "$2" -f Makefile -f - libgpg_error_la-spawn-posix.lo <<'STRICT'
override CFLAGS += -Werror=implicit-function-declaration
STRICT
        file -b "$2/libgpg_error_la-spawn-posix.o" | grep -q '^WebAssembly '
        echo 'PASS libgpg-error spawn-posix.c compiled for WASI'
        exit 77
        ;;
    *)
        echo "Unexpected make command: $*" >&2
        exit 1
        ;;
esac
EOF
chmod +x "$work/bin/make"

# Require build.sh to set up its own WASI tools and flags.
unset ASHELL_WASI_HOST ASHELL_WASI_OVERLAY CC CXX AR RANLIB NM STRIP CPPFLAGS LIBS

status=0
PATH="$work/bin:$PATH" bash "$repo/ports/gpg/build.sh" "$cache" "$work/catalog" > "$work/build.log" 2>&1 || status=$?
if [[ $status != 77 ]] || ! grep -Fxq 'PASS libgpg-error spawn-posix.c compiled for WASI' "$work/build.log"; then
    cat "$work/build.log" >&2
    exit 1
fi
echo 'PASS libgpg-error spawn-posix.c compiled for WASI'
