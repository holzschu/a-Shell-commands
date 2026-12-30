#!/bin/bash
# Exercise the documented Lynx build through validation of the finished module.
set -euo pipefail
unset CDPATH
here=$(cd "$(dirname "$0")" && pwd)
inputs=${1:?pass the directory containing the pinned Lynx and ncurses archives}
work=${2:?pass a new absolute directory for test receipts}
app=${ASHELL_SOURCE:-}
: "${WASI_SDK_PATH:?set WASI_SDK_PATH to WASI SDK 34}"
pin=$(<"$here/../rust-pkg/process-overlay-version")

inputs=$(cd "$inputs" && pwd -P)
mkdir "$work"
git init --quiet --template= "$work/stale"
mkdir "$work/stale/process-overlay"
printf 'gitdir: %s\n' "$work/stale/.git" > "$work/overlay.gitfile"

run_build() {
    local row=$1 checkout=$2 expected=$3 status=0 archive
    mkdir "$work/$row"
    for archive in lynx2.9.3.tar.bz2 ncurses-6.6.tar.gz; do
        ln -s "$inputs/$archive" "$work/$row/$archive"
    done
    ASHELL_SOURCE="$checkout" bash "$here/build.sh" "$work/$row" "$work/$row" \
        > "$work/$row/stdout" 2> "$work/$row/stderr" || status=$?
    printf '%s exit=%s\n' "$row" "$status"
    if [[ $status != "$expected" ]]; then
        cat "$work/$row/stdout"
        cat "$work/$row/stderr" >&2
        return 1
    fi
    grep -Fx 'lynx2.9.3.tar.bz2: OK' "$work/$row/stdout"
    grep -Fx 'ncurses-6.6.tar.gz: OK' "$work/$row/stdout"
}

assert_no_extraction() {
    local build
    build=$(sed -n 's/^Build directory //p' "$work/$1/stdout")
    test -d "$build"
    test ! -e "$build/lynx"
    test ! -e "$build/curses"
}

check_no_checkout() {
    local row=$1 checkout=$2
    run_build "$row" "$checkout" 1
    cat "$work/$row/stderr" >&2
    grep -Fxq "No a-Shell Git checkout at ASHELL_SOURCE=$checkout" "$work/$row/stderr"
    if grep -q '^Fetch it with:' "$work/$row/stderr"; then
        echo 'Unexpected fetch advice for a path without a checkout' >&2
        return 1
    fi
    assert_no_extraction "$row"
}

run_build missing "$work/stale" 1
grep -Fq "Missing wasm-process revision $pin in ASHELL_SOURCE=$work/stale" "$work/missing/stderr"
grep -Fq "fetch https://github.com/holzschu/a-shell.git $pin" "$work/missing/stderr"
assert_no_extraction missing
echo 'PASS missing overlay prints the upstream fetch before extracting the release archives'

check_no_checkout nested "$work/stale/process-overlay"
echo 'PASS empty directory inside another checkout gets no fetch advice'
check_no_checkout gitfile "$work/overlay.gitfile"
echo 'PASS Git pointer file gets no fetch advice'

(
    # A locally built SDK may lack the clang.cfg shipped in release archives.
    sdk=$(cd "$WASI_SDK_PATH" && pwd -P)
    export LYNX_CHECK_CLANG="$sdk/bin/clang"
    export WASI_SDK_PATH="$work/sdk"
    mkdir -p "$WASI_SDK_PATH/bin"
    ln -s "$sdk"/{VERSION,share} "$WASI_SDK_PATH/"
    ln -s "$sdk"/bin/{llvm-ar,llvm-nm,llvm-ranlib} "$WASI_SDK_PATH/bin/"
    cat > "$WASI_SDK_PATH/bin/clang" <<'CLANG'
#!/bin/sh
exec "$LYNX_CHECK_CLANG" --no-default-config --target=wasm32-wasi "$@"
CLANG
    chmod +x "$WASI_SDK_PATH/bin/clang"

    # An exported Bash function takes precedence over a compiler found on PATH.
    # shellcheck disable=SC2329
    clang() {
        echo 'Unexpected unqualified clang invocation' >&2
        return 1
    }
    export -f clang
    run_build present "$app" 0
)
module=$(tail -n 1 "$work/present/stdout")
test -s "$module"
wasm-tools validate "$module"
printf 'PASS built and validated %s\n' "$module"
