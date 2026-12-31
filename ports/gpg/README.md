# Offline GnuPG for a-Shell

Install GnuPG and both helpers with one optional Wasm package. GnuPG 2.5.24 and its agent use the shared [fork build](../../rust-pkg/README.md#build-a-c-command-that-forks). The app needs a process-enabled WasmKit with indexed fork, executable lookup and image replacement. Pinentry 1.3.3 uses the spawn profile because it never forks. All three commands stay outside the app.

## Check a connected OpenPGP card

With the public `pkg install gpg` launcher, plain `gpg --card-status` uses the app's `openpgp-card-status` command when available. It reports the first OpenPGP application's ID, version, manufacturer ID and serial number from a reader that iOS exposes through CryptoTokenKit. The output identifies the card, so redact the application ID and serial number before sharing it.

This read-only check does not start scdaemon, request a PIN or enable card-backed signing or decryption. It does not start NFC scanning. The Wasm binary itself has no smart card transport. Older apps, private catalog launchers and invocations with additional arguments such as `--with-colons` still use GnuPG directly and can report "Not supported".

## Build a private catalog

Use an Apple Silicon Mac with `yat2m` from libgpg-error, WASI SDK 34, Binaryen 133, wasm-tools, pkg-config, jq, uv and the Rust toolchain pinned in `rust-pkg/rust-toolchain-version`. Follow the linked setup to fetch the pinned overlay. Use absolute paths without spaces.

```sh
export WASI_SDK_PATH=/opt/wasi-sdk-34.0
export ASHELL_SOURCE="$PWD/process-overlay"
work=$(mktemp -d)
bash ports/gpg/build.sh "$work/cache" "$work/catalog"
```

The build writes `gpg.1` and `gpg-agent.1` to `$work/catalog/man/man1`. Run `sh ports/gpg/test-man-pages.sh "$work/catalog"` with mandoc installed. Copy both files into the repository's `man/man1` when updating the public package. The public installer indexes them for `man gpg` and `man gpg-agent`. For a private catalog, copy them to `~/Library/man/man1` and run `mandocdb ~/Library/man` manually.

These are the upstream GnuPG 2.5.24 manuals (GPL-3.0-or-later). The matching source archive and COPYING are in the catalog's `sources` directory. The manuals also describe features outside this offline port.

To rebuild from a downloaded catalog, change into its `sources` directory. Follow the [overlay setup](../../rust-pkg/README.md#set-up-once) there. Set the same SDK and overlay variables, then run `bash ports/gpg/build.sh "$PWD" "$work/rebuilt"` with a fresh work directory. The first argument lets the builder verify and reuse the supplied source archives.

The cache holds verified archives and a fresh work directory per build. Choose a new catalog directory on each run. All three images must validate and have no socket imports. The client and agent must import process_fork. The terminal helper must import process_tty and omit process_fork. Compare their SHA-256 digests between builds. Keep the complete catalog together, including `sources/`. Use a trusted HTTPS server and set `PKG_SERVER` to its root in a-Shell.

```sh
pkg install gpg
gpg --version
```

The installer checks the SHA-256 digests of the client and the helper archive. It installs the client in `$HOME/Documents/bin` and both helpers in `$HOME/Documents/share/gpg`. The launcher runs `exec wasmkit` with the original arguments. The client starts the matching agent with `--server` and passes it the absolute path to Pinentry. A stale standalone agent can otherwise fail with `do_getpin: error spawning thread` before Pinentry shows a prompt.

The catalog still includes standalone helpers. To upgrade a previous pkg installation, remove the old client with `pkg remove gpg` before installing the new one. The keyring lives outside the package. Move any hand-written launcher out of the way first. The installer refuses to overwrite it.

## First run in a-Shell

GnuPG uses `$HOME/.gnupg` by default. To try the command with a separate empty keyring, create a private directory and set `GNUPGHOME` for one run. Leave `HOME` unchanged so the client can locate the installed agent.

```sh
mkdir -m 700 "$HOME/Documents/gpg-test" &&
    GNUPGHOME="$HOME/Documents/gpg-test" gpg --batch --no-autostart --list-keys
```

For a standalone module, replace `gpg` with `wasmkit /path/to/gpg.wasm`. If an existing parent directory gives "No such file or directory", check whether the app resolves absolute paths outside the launch directory for indexed commands. Pointing GnuPG at a directory relative to the current working directory could load someone else's configuration.

## Test symmetric encryption

Listing an empty keyring can work without an agent. For `gpg -c`, the client starts a Worker for `gpg-agent --server`. Interactive use also needs a free Worker for Pinentry.

### Copy a local build by hand

Use a fresh manual installation, separate from a `pkg` installation. Copy these three files from the same build into a-Shell, keeping the directory layout:

```text
catalog/gpg.wasm                     -> ~/Documents/gpg.wasm
catalog/share/gpg/gpg-agent.wasm     -> ~/Documents/share/gpg/gpg-agent.wasm
catalog/share/gpg/pinentry-tty.wasm  -> ~/Documents/share/gpg/pinentry-tty.wasm
```

With older builds the two helpers are at the top level of the catalog. Copy them to the same destinations above. If you already use `pkg`, update the package instead of replacing its files.

You'll also need to set the executable bit for the auxiliary commands (`chmod +x  ~/Documents/share/gpg/gpg-agent.wasm`, `chmod +x ~/Documents/share/gpg/pinentry-tty.wasm`).

Only the client needs a launcher. For example, `~/Documents/bin/gpg` can contain:

```sh
#!/bin/sh
exec wasmkit "$HOME/Documents/gpg.wasm" "$@"
```

Keep your existing `GNUPGHOME` setting if you use a custom keyring. It does not select the agent. The client opens the agent module directly, so scripts named `gpg-agent` or `pinentry` in `bin` have no effect. The client never searches the current directory or `PATH` for helpers.

If `Documents/share/gpg` is absent, older standalone installs use `$HOME/Documents/bin/gpg-agent.wasm3` and `$HOME/Documents/bin/pinentry-tty.wasm3`. An incomplete `share/gpg` never falls back to those files. An explicit `--agent-program` selects a different agent and bypasses the package's Pinentry selection.

The client and agent use pipes for the Assuan protocol and pass a separate terminal descriptor to the helper. Interactive prompts require a host that preserves terminal attributes for inherited descriptors and honors disabled echo. The helper refuses redirected input or stderr and ignores paths supplied through the Assuan ttyname option.

In a fresh test directory with the client installed, run `sh /path/to/test-interactive.sh` or use the following commands with a disposable file and a public test phrase. Check that the phrase stays hidden, normal input returns and the two hashes match.

```sh
mkdir -m 700 keys &&
gpg --no-options --homedir keys -c myFile.md &&
gpg --no-options --homedir keys -o recovered -d myFile.md.gpg &&
sha256 myFile.md recovered
```

For a separate headless check, use a fresh directory with the client, agent and a disposable file named `myFile.md`. Loopback mode supplies a public test string on standard input and bypasses the terminal helper.

```sh
mkdir -m 700 keys &&
printf 'test-only\n' > test-input &&
wasmkit ./gpg.wasm --no-options --homedir keys --agent-program "$PWD/gpg-agent.wasm" \
    --batch --pinentry-mode loopback --passphrase-fd 0 -c myFile.md < test-input &&
wasmkit ./gpg.wasm --no-options --homedir keys --agent-program "$PWD/gpg-agent.wasm" \
    --batch --pinentry-mode loopback --passphrase-fd 0 -o recovered -d myFile.md.gpg < test-input &&
cmp myFile.md recovered
```

For `IPC connect call failed`, check the agent path and whether the app can start a Worker. For `No pinentry`, check the installed helper and the app’s terminal support, or use the loopback example above. A lock warning for `random_seed` means libgcrypt could not use the seed file. It can occur even when the round trip succeeds.

Use an isolated keyring. No GUI pinentry, dirmngr, keyserver, smartcard, daemon or compressed packet support is included. The agent uses `ashell_v1.process_chmod_at` to restrict its private key directory. This needs a host with confined permission changes and iOS 26 or newer. The a-Shell recipe enforces owner-only mode `0700` on existing `private-keys-v1.d` directories. The test starts that directory at `0755` and checks for `0700` from outside the guest. It also checks a separate empty GnuPG home with `gpg --list-keys --no-autostart`. Mode `0700` produces no unsafe-permissions or ownership warning. Mode `0755` produces an unsafe-permissions warning while ownership remains valid. The current build cannot lock key material in memory. Keep real keys out of test runs.

Run `bash ports/gpg/test.sh "$HOME/Documents/bin/gpg"` from a writable directory with Bash, OpenSSL and Perl available. The test uses disposable keyrings and exercises key generation, transfer, signing, tamper detection, encryption, decryption and passphrase handling. Remove the client and its private helpers with `pkg remove gpg`. Separately installed commands have their own receipts. Keyrings are outside the packages.

For a key-free check on the macOS WasmKitCommand test host, run the focused test with the headless Runner that maps the `cwd` subdirectory to the guest root.

```sh
bash ports/gpg/test-homedir.sh /absolute/path/to/Runner /absolute/path/to/gpg.wasm
bash ports/gpg/test-pinentry.sh /absolute/path/to/Runner /absolute/path/to/catalog
```

The client must warn for mode `0755` on `/unsafe`, `/./unsafe` and `/rings/bad`. It must be quiet about permissions on `/unsafe` at mode `0700`. The port patch makes the homedir check inspect `/` as the parent of a single-component absolute path.

## Redistribution

The GnuPG 2.5.24 headers in `g10/gpg.c` and `agent/gpg-agent.c` specify GPL-3.0-or-later. Follow the [maintainer's distribution guidance](https://github.com/holzschu/a-Shell-commands/pull/106#issuecomment-7692524970). Keep the commands in the optional catalog.

The source directory contains the seven upstream archives, their license files, the GnuPG, Pinentry and libassuan patches, the nPth header adaptation, the build recipe and the BSD-3-Clause process overlay with its notice. The terminal helper is GPL-2.0-or-later. See the upstream notices for libgcrypt, libgpg-error, libassuan, libksba and nPth. Provide the corresponding source with the binary downloads. Preserve the ability to rebuild with modified libraries, including the statically linked LGPL components. Check all toolchain runtime notices and distribution obligations before hosting a release.
