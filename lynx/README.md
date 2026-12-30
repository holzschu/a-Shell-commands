# Lynx 2.9.3 for a-Shell

This opt-in package runs Lynx under WasmKit. The HTTPS loader forks a child, connects its stdout to a pipe and calls `execvp("curl", argv)`. The worker runs the packaged curl command and the parent reads through EOF before calling `waitpid`. Lynx parses the HTML and resolves relative links. No shell interprets a URL.

## Build on Apple Silicon

Use WASI SDK 34, Binaryen 133, wasm-tools, Homebrew ncurses for the host `tic` and `infocmp` tools, and the Rust toolchain named in `rust-pkg/rust-toolchain-version`. Set `WASI_SDK_PATH` to the SDK root and `ASHELL_SOURCE` to the absolute path of a `holzschu/a-shell` checkout containing the commit in `rust-pkg/process-overlay-version`. If the checkout lacks that commit, follow the fetch command printed by the build. You can also use the [shared overlay setup](../rust-pkg/README.md#set-up-once) and leave `ASHELL_SOURCE` unset.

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

Run `bash lynx/check-configure.sh "$work" "$build/nc" "$work/configure-check"` with the same SDK and checkout, a prebuilt WASI ncurses prefix from a prior Lynx build, and `pkg-config` on PATH. The check tests configure with host ncurses metadata and with strict WASI linker diagnostics, then compiles only `HTAAProt.o`.

On macOS, run `bash lynx/check-startup.sh "$runner" "$module" "$work/startup-check"` with absolute paths to the WasmKit test runner and built module. Use the [WasmKitCommand test host](https://github.com/holzschu/WasmKitCommand/tree/a1c0c84/tests) with a runner that maps `cwd/` to the guest root, forwards the command environment and returns the guest exit status. Use a debug build with guest file tracing enabled to check where Lynx creates its temporary pages. The test uses `expect` to start Lynx both with its built-in terminal settings and with the `xterm-256color` entry from the pinned a-Shell checkout. Lynx reserves 128 KiB of Wasm stack for ncurses to read that file.

In a-Shell with [absolute path support](https://github.com/holzschu/a-shell/pull/1305), run `dash lynx/check-cwd.sh new-directory wasmkit "$PWD/lynx.wasm"` from the checkout with the module at its root. The test checks the default listing and an explicit file from a fresh directory.

## Run

Copy the module into a writable directory and run these commands there in `dash`. By default, Lynx opens the invocation folder when started without a URL. It uses compiled defaults unless you select a configuration with `-cfg` or `LYNX_CFG`. If Lynx cannot find the default temporary directory or the path is not a directory, it uses the invocation folder. You can still set `LYNX_TEMP_SPACE` to a guest directory.

```sh
wasmkit lynx.wasm
wasmkit lynx.wasm -dump ./page.html
```

For HTTPS, use an a-Shell build with indexed WasmKit fork, native worker exec, a registered curl command, a trusted CA bundle and pipe EOF before reap.

```sh
wasmkit lynx.wasm -dump -list_decoded- -restrictions=exec,shell,file_url https://example.com/
```

The loader accepts text/html over HTTPS GET with no MIME parameters or a single UTF-8 or US-ASCII charset. It follows 301, 302, 303, 307 and 308 redirects. It rejects POST, HEAD, HTTP and redirects to non-HTTPS destinations. Curl ignores user configuration and verifies the peer certificate. Each request has a 25-second timeout and a 4 MiB body limit. Lynx handles redirects itself, so links use the final URL. The `-validate` option also restricts HTTPS redirects. Use the explicit restrictions above for this check.

`Can't access startfile` means Lynx could not load the initial URL and exited with an error. For HTTPS, this can happen when curl fails, the server refuses the request, or the response falls outside the limits above. Run this command and paste one HTTPS URL at the prompt to see the response with the loader's curl options.

```sh
printf 'HTTPS URL> ' &&
IFS= read -r url &&
curl -q -fsS --globoff --proto '=https' --max-time 25 --max-filesize 4194304 \
    -o /dev/null -w 'HTTP %{http_code}\nRedirect: %{redirect_url}\nContent-Type: %{content_type}\n' \
    -- "$url"
```

For HTTP 301, 302, 303, 307 or 308 with an HTTPS destination, run the command again and paste that URL at the prompt. HTTP 403 means the server refused the request. The status alone does not explain why.
