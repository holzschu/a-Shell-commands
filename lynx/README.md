# Lynx 2.9.3 for a-Shell

This opt-in package runs Lynx under WasmKit. The HTTPS loader forks a child, connects its stdout to a pipe and calls `execvp("curl", argv)`. The worker runs the packaged curl command and the parent reads through EOF before calling `waitpid`. Lynx parses the HTML and resolves relative links. No shell interprets a URL.

## Build on Apple Silicon

Use WASI SDK 34, Binaryen 133, wasm-tools and the Rust toolchain named in `rust-pkg/rust-toolchain-version`. Set `WASI_SDK_PATH` to the SDK root and `ASHELL_SOURCE` to the absolute path of a `holzschu/a-shell` checkout containing the commit in `rust-pkg/process-overlay-version`. If the checkout lacks that commit, follow the fetch command printed by the build. You can also use the [shared overlay setup](../rust-pkg/README.md#set-up-once) and leave `ASHELL_SOURCE` unset.

From the repository root, choose an absolute build directory without spaces.

```sh
work=$(mktemp -d)
curl -q -fsSL --proto '=https' --proto-redir '=https' --output-dir "$work" \
    -O https://invisible-mirror.net/archives/lynx/tarballs/lynx2.9.3.tar.bz2 \
    -O https://invisible-mirror.net/archives/ncurses/ncurses-6.6.tar.gz
bash lynx/build.sh "$work" "$work"
```

The build verifies both archives before extraction and prints the path to `lynx.wasm`. It links through `rust-pkg/build-fork.sh`. Each build uses a fresh directory.

Run `bash lynx/check-build.sh "$work" "$work/overlay-check"` with the same archives, tools, SDK and upstream checkout. The check exercises invalid overlay paths and a checkout missing the pin, then builds Lynx and validates the finished Wasm module.

## Run

Use an a-Shell build with indexed WasmKit fork, native worker exec, a registered curl command, a trusted CA bundle and pipe EOF before reap. Copy the module into a writable directory and run these commands there in `dash`. On an iPhone, the Wasm module may not have access to the app's temporary directory. `LYNX_TEMP_SPACE=./` keeps Lynx temporary files in the current directory for this command.

```sh
touch lynx.cfg
LYNX_TEMP_SPACE=./ wasmkit lynx.wasm -cfg=./lynx.cfg -dump -list_decoded- -restrictions=exec,shell,file_url https://example.com/
```

The loader accepts text/html over HTTPS GET with no MIME parameters or a single UTF-8 or US-ASCII charset. It follows 301, 302, 303, 307 and 308 redirects. It rejects POST, HEAD, HTTP and redirects to non-HTTPS destinations. Curl ignores user configuration and verifies the peer certificate. Each request has a 25-second timeout and a 4 MiB body limit. Lynx handles redirects itself, so links use the final URL. The `-validate` option also restricts HTTPS redirects. Use the explicit restrictions above for this check.

On an iPhone running a-Shell Full, this command printed the page text and exited with status 0. Interactive terminal navigation still needs a device run.
