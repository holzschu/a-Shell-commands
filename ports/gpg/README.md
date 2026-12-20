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

GnuPG uses `$HOME/.gnupg` by default. To try the command with a separate empty keyring, create a private directory and set `GNUPGHOME` for one run. Leave `HOME` unchanged so the client can locate the installed agent.

```sh
mkdir -m 700 "$HOME/Documents/gpg-test" &&
    GNUPGHOME="$HOME/Documents/gpg-test" gpg --batch --no-autostart --list-keys
```

For a standalone module, replace `gpg` with `wasmkit /path/to/gpg.wasm`. If an existing parent directory gives "No such file or directory", check whether the app resolves absolute paths outside the launch directory for indexed commands. Pointing GnuPG at a directory relative to the current working directory could load someone else's configuration.

## Test symmetric encryption

Listing an empty keyring can work without an agent. For `gpg -c`, the client starts a Worker for `gpg-agent --server`. If you copied the modules by hand, give `--agent-program` the absolute path to the matching agent. Putting it next to the client does not install it. With both packages installed by `pkg`, omit `--agent-program` and its argument.

Run this in a fresh test directory with the two trusted modules and a disposable file named `myFile.md`. The port has no external pinentry program. The example uses an isolated keyring and a public test string on standard input.

```sh
mkdir -m 700 keys &&
printf 'test-only\n' > test-input &&
wasmkit ./gpg.wasm --no-options --homedir keys --agent-program "$PWD/gpg-agent.wasm" \
    --batch --pinentry-mode loopback --passphrase-fd 0 -c myFile.md < test-input &&
wasmkit ./gpg.wasm --no-options --homedir keys --agent-program "$PWD/gpg-agent.wasm" \
    --batch --pinentry-mode loopback --passphrase-fd 0 -o recovered -d myFile.md.gpg < test-input &&
cmp myFile.md recovered
```

For `IPC connect call failed`, check the agent path and whether the app can start a Worker. For `No pinentry`, check the loopback options. A lock warning for `random_seed` means libgcrypt could not use the seed file. It can occur even when the round trip succeeds.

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
