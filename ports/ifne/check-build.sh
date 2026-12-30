#!/usr/bin/env bash
# Build the real port with a Clang that defaults to the old target and lacks a sysroot.
set -euo pipefail
unset CDPATH

here=$(cd "$(dirname "$0")" && pwd)
archive=${1:?pass the cached moreutils-0.70.tar.xz}
sdk=$(cd "${WASI_SDK_PATH:?set WASI_SDK_PATH}" && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-ifne-check.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
custom="$work/custom SDK"
mkdir -p "$custom/bin" "$custom/share"

ln -s "$sdk/share/wasi-sysroot" "$custom/share/wasi-sysroot"
# Isolate compiler defaults. The real Clang still compiles and links the port.
export IFNE_CHECK_CLANG="$sdk/bin/clang"
cat > "$custom/bin/clang" <<'CLANG'
#!/bin/sh
exec "$IFNE_CHECK_CLANG" --no-default-config --target=wasm32-wasi "$@"
CLANG
chmod +x "$custom/bin/clang"
cp "$sdk/VERSION" "$custom/VERSION"

if ! WASI_SDK_PATH="$custom" \
    bash "$here/build.sh" "$work/out" "$archive" 2>"$work/compiler.log"; then
    cat "$work/compiler.log" >&2
    exit 1
fi
if grep -F "warning: argument '--target=wasm32-wasi'" "$work/compiler.log"; then
    exit 1
fi
wasm-tools print "$work/out/ifne.wasm" > "$work/ifne.wat"
grep -Fq '(import "ashell_v1" "process_spawn_at"' "$work/ifne.wat"
grep -Fq '(import "ashell_v1" "process_wait"' "$work/ifne.wat"
echo 'ifne builds with the selected SDK sysroot and Preview 1 target'

# A readerless stdout is a real write failure in inverse mode. Create the
# pipe before exec so this check does not depend on scheduling or pipe size.
cc "$work/out/moreutils-0.70/ifne.c" -o "$work/ifne"
LC_ALL=C python3 - "$work/ifne" <<'PY'
import os
import select
import subprocess
import sys

reader, writer = os.pipe()
os.close(reader)
with os.fdopen(writer, "wb") as stream:
    result = subprocess.run([sys.argv[1], "-n", "true"], input=b"x", stdout=stream,
                            stderr=subprocess.PIPE, restore_signals=False)
if result.returncode != 1 or b"Broken pipe" not in result.stderr:
    sys.exit(f"unexpected inverse-mode result: {result!r}")

# The first byte starts the child. Wait for it to close stdin before
# sending the second byte so even a large pipe must report EPIPE.
with subprocess.Popen([sys.argv[1], "sh", "-c", "exec 0<&-; echo ready; exit 23"],
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                      stderr=subprocess.PIPE) as child:
    child.stdin.write(b"x")
    child.stdin.flush()
    if not select.select([child.stdout], [], [], 10)[0] or child.stdout.readline() != b"ready\n":
        child.kill()
        sys.exit("child did not close stdin")
    _, error = child.communicate(b"y", timeout=10)
    if child.returncode != 23 or error:
        sys.exit(f"closed child stdin: {child.returncode}, {error!r}")
PY
echo 'ifne distinguishes closed stdout from closed child stdin'
