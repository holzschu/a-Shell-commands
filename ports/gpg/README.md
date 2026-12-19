# Offline GnuPG for a-Shell

Build two optional Wasm packages from GnuPG 2.5.24. Both use the shared [fork build](../../rust-pkg/README.md#build-a-c-command-that-forks). The app needs a process-enabled WasmKit with indexed fork, executable lookup and image replacement. Neither program is linked into the app.

## Build a private catalog

Use an Apple Silicon Mac with WASI SDK 34, Binaryen 133, wasm-tools, pkg-config, jq, uv and the Rust toolchain pinned in `rust-pkg/rust-toolchain-version`. Follow the linked setup to fetch the pinned overlay. Use absolute paths without spaces.

```sh
export WASI_SDK_PATH=/opt/wasi-sdk-34.0
export ASHELL_SOURCE="$PWD/process-overlay"
work=$(mktemp -d)
bash ports/gpg/build.sh "$work/cache" "$work/catalog"
```

To rebuild from a downloaded catalog, change into its `sources` directory. Follow the [overlay setup](../../rust-pkg/README.md#set-up-once) there. Set the same SDK and overlay variables, then run `bash ports/gpg/build.sh "$PWD" "$work/rebuilt"` with a fresh work directory. The first argument lets the builder verify and reuse the supplied source archives.

The cache holds verified archives and a fresh work directory per build. Choose a new catalog directory on each run. Both images must validate, import the a-Shell process calls and have no WASI socket imports. Compare their SHA-256 digests between builds. Keep the complete catalog together, including `sources/`. Use a trusted HTTPS server and set `PKG_SERVER` to its root in a-Shell.

```sh
pkg install gpg-agent
pkg install gpg
gpg --version
```

The shared installer verifies each image by digest and installs it under `$HOME/Documents/bin` with the WasmKit suffix `.wasm3`. The client starts the installed helper with `--server` through fork and exec. It exchanges Assuan messages over pipes and closes the session on exit. The helper is single-threaded. It does not listen on a socket. The client never searches the current directory or PATH for the agent. A caller can still specify a path with `--agent-program`.

## First run in a-Shell

WasmKit exposes the launch directory as `/`. The iOS path in `$HOME` may be outside that directory. Use a new private local directory you control. Keep `HOME` unchanged so the client can locate the installed agent.

```sh
mkdir -m 700 gpg-test && cd gpg-test && GNUPGHOME=/.gnupg gpg --batch --no-autostart --list-keys
```

This creates an empty keyring in `gpg-test/.gnupg`. For a standalone module, replace `gpg` with `wasmkit /path/to/gpg.wasm`. Repeat the assignment for each command in that same directory. Do not export it in your shell profile. Changing directories would select a different keyring and could load someone else's configuration. For an existing directory inside the guest, use `--homedir` with its guest path.

Use an isolated keyring and loopback pinentry. No GUI pinentry, dirmngr, keyserver, smartcard, daemon or compressed packet support is included. The agent uses `ashell_v1.process_chmod_at` to restrict its private key directory. This needs a host with confined permission changes and iOS 26 or newer. The a-Shell recipe enforces owner-only mode `0700` on existing `private-keys-v1.d` directories. The test starts that directory at `0755` and checks for `0700` from outside the guest. It also checks a separate empty GnuPG home with `gpg --list-keys --no-autostart`. Mode `0700` produces no unsafe-permissions or ownership warning. Mode `0755` produces an unsafe-permissions warning while ownership remains valid. The current build cannot lock key material in memory. Keep real keys out of test runs.

Run `bash ports/gpg/test.sh "$HOME/Documents/bin/gpg"` from a writable directory with Bash, OpenSSL and Perl available. The test uses disposable keyrings and exercises key generation, transfer, signing, tamper detection, encryption, decryption and passphrase handling. Remove the commands with `pkg remove gpg` and `pkg remove gpg-agent`. Keyrings are outside the packages.

For a key-free check on the macOS WasmKitCommand test host, run the focused test with the headless Runner that maps the `cwd` subdirectory to the guest root.

```sh
bash ports/gpg/test-homedir.sh /absolute/path/to/Runner /absolute/path/to/gpg.wasm
```

The client must warn for mode `0755` on `/unsafe`, `/./unsafe` and `/rings/bad`. It must be quiet about permissions on `/unsafe` at mode `0700`. The port patch makes the homedir check inspect `/` as the parent of a single-component absolute path.

## Redistribution

The GnuPG 2.5.24 headers in `g10/gpg.c` and `agent/gpg-agent.c` specify GPL-3.0-or-later. Follow the [maintainer's distribution guidance](https://github.com/holzschu/a-Shell-commands/pull/106#issuecomment-7692524970). Keep the commands in the optional catalog.

The source directory contains the six upstream archives, their license files, the GnuPG and libassuan patches, the nPth header adaptation, the build recipe and the BSD-3-Clause process overlay with its notice. See the upstream notices for libgcrypt, libgpg-error, libassuan, libksba and nPth. Provide the corresponding source with the binary downloads. Preserve the ability to rebuild with modified libraries, including the statically linked LGPL components. Check all toolchain runtime notices and distribution obligations before hosting a release.
