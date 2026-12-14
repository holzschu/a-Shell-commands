# GnuPG 2.5.24 for a-Shell

The native target builds an offline OpenPGP command for a single-use a-Shell extension worker. The standalone CLI linked to the same static library passed the iOS Simulator tests. No app target or command catalog has been modified. The extension execution path and physical device remain unverified.

## Build the native libraries

Use an Apple Silicon Mac with Xcode, pkg-config, Perl, OpenSSL and LLVM objcopy. The 2026-12-14 build used Apple Clang 21.0.0, iPhoneOS and iPhoneSimulator SDKs 27.2, LLVM 23.1.6 and the ShellWorker deployment target of iOS 26.0. Set OBJCOPY if llvm-objcopy is outside /opt/homebrew/opt/llvm/bin. Run from the repository root with a dedicated scratch directory whose path contains no spaces.

```bash
set -eo pipefail
work=$(mktemp -d /private/tmp/gpg.XXXXXX)
nice -n 15 bash ports/gpg/native.sh "$work" iphoneos | tee "$work/device.log"
nice -n 15 bash ports/gpg/native.sh "$work" iphonesimulator | tee "$work/simulator.log"
sim=$(sed -n 's/^Native build in //p' "$work/simulator.log")
bash "$sim/test.sh" "$sim" "$work" "$UDID"
```

The last command requires a booted arm64 simulator identified by UDID. Only the simulator owner runs it. Each build uses at most two make jobs, checks the SHA-256 of every source archive from [GnuPG](https://gnupg.org/ftp/gcrypt/), and extracts a new build tree. Repeated runs reuse the archives. Discard the dedicated scratch directory to remove the builds.

Each printed build directory contains libashell-gpg.a, worker.h, gpg-worker, platform.log, linkage.log and symbols.log. The simulator build also includes test.sh. The archive combines the CLI, agent, Libgcrypt 1.12.4, libgpg-error 1.61, Libassuan 3.0.2 and nPth 1.8. Libksba 1.9.1 is built for configuration. Only Apple system libraries remain dynamic in the standalone harness. The device harness is an unsigned link check.

The agent runs on an nPth thread with a private Unix socket pair. The CLI closes its Assuan session and joins the agent before secure memory cleanup. External helpers fail closed. Use loopback pinentry for protected keys. The build disables smart cards, keyboxd, directory services and external pinentry. CommonCrypto supplies cryptographically secure random bytes and fails the operation on RNG error. The SDK lacks the getentropy declaration and macOS libproc.h, so the port uses CCRandomGenerateBytes and _NSGetExecutablePath.

## Worker integration contract

Link the matching libashell-gpg.a with -liconv -lz -lbz2 in a disposable ShellWorker extension only. Retain the exported C entry with -Wl,-u,_ashell_gpg_main when resolving it through the command registry. Its signature is `int ashell_gpg_main(int argc, char **argv)`. Do not register the hidden ashell_gpg_run function, put the command in the host app, or recycle the process after the call. GnuPG and nPth retain process state. Preserve the command's cwd, pass an explicit private --homedir and keep stderr separate from binary stdout.

The adapter verifies the ShellWorker executable and its matching extension directory. It requires `ios_is_registered_worker_root()` on the calling thread. Environment variables cannot establish that identity and a guest can replace them during exec. The adapter borrows the streams from `ios_stdin`, `ios_stdout` and `ios_stderr`. A missing worker context, unusable streams or a second call returns 126.

Use the worker-only catalog entry `["MAIN", "ashell_gpg_main", "", "no"]` for `gpg` with the worker's executable placeholder in `bin/gpg`. The app needs the registered native exec path in ios_system and WasmKitCommand. The package does not change installed app targets.

## Check the indexed path

Build the test caller with the same SDK and overlay checkout as the other indexed commands. Use WASI SDK 34 for this caller. The GnuPG code runs in the native child. The private socket pair used by its embedded agent requires Unix sockets outside the Preview 1 guest.

```sh
bash rust-pkg/build-fork.sh "$work/fork-gpg.wasm" ports/gpg/fork-gpg.c
```

In an integration build with the above worker registration, place the caller in a writable directory and run the following there.

```sh
mkdir -m 700 gnupg-test
printf abc > sample
wasmkit fork-gpg.wasm --no-options --batch --homedir ./gnupg-test --print-md SHA256 sample
```

The expected SHA-256 starts with `BA7816BF 8F01CFEA` and ends with `F20015AD`. The caller waits for the child and returns its exit code. This also exercises a literal argument vector and inherited stdout.

## Simulator checks

The standalone harness checks that an ordinary host process cannot enter the worker adapter. It runs the CLI once and verifies that a second invocation fails. The indexed check uses the a-Shell broker fixture with the worker and host loaded in the same Simulator process. Each invocation starts a fresh executable. Both paths passed the following offline checks.

- Generate keys, exchange public keys and restore a signing key into a separate home.
- Verify a detached signature, then reject a modified message.
- Encrypt and decrypt a binary file, reject a different key and detect modified ciphertext.
- Reject a wrong passphrase and sign with the correct passphrase.

The tests use disposable keyrings and generated passphrases. The simulator fixture does not establish extension retirement, cancellation or file provider access on a device.
