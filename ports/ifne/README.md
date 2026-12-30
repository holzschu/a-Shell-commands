# ifne for a-Shell

`ifne` runs a command only when standard input contains data and forwards the stream. With `-n`, it runs the command only on empty input and passes nonempty input through. This port builds only the `ifne` command from moreutils 0.70.

## Build and test

Set `WASI_SDK_PATH` and `ASHELL_SOURCE` to the SDK 34 directory and the pinned overlay checkout as described in the [spawn linker setup](../../rust-pkg/README.md#link-a-command-that-uses-posix-spawn). With Bash and wasm-tools available, build from the repository root:

```sh
bash ports/ifne/build.sh /tmp/ifne-build
```

The output directory must be new. It contains the verified release archive, patched source tree, `ifne.wasm` and `SHA256SUMS`. For an offline rebuild, pass the verified archive as the second argument. Build again into a second new directory and compare the two `SHA256SUMS` files.

The build check also uses the host C compiler and Python 3 to test both ends of a closed pipe.

The shared linker explicitly selects `wasm32-wasip1` and the sysroot under `WASI_SDK_PATH`. It supplies the process overlay flags itself. Run `bash ports/ifne/check-build.sh /path/to/moreutils-0.70.tar.xz` to check the build with a Clang that defaults to the old target and has no default sysroot.

For a native control, extract the original archive, run `make ifne` in the extracted directory, and pass the absolute path of that executable to `sh ports/ifne/test.sh`. On an a-Shell integration build with the process overlay, run the same fixture from a writable directory:

```sh
sh /path/to/ports/ifne/test.sh wasmkit /path/to/ifne.wasm
```

The smoke test checks byte-for-byte transfer of a stream larger than a pipe buffer, a child that exits without reading its input, both conditional modes, arguments, working directory, environment, exit status, and a missing executable. It uses registered `cat`, `echo` and `sh` commands. Set `IFNE_TEST_SHELL=dash` if that is the registered shell name.

The port changes the stock `fork` and `execvp` path to `posix_spawnp` with file actions. The shared linker runs in `--spawn` mode and provides the SDK's process spawn, pipe and wait support. A plain WASI Preview 1 host lacks those imports. The patch also treats a closed child stdin pipe as normal and waits for the child to get its exit status.

## Redistribution

The [Debian moreutils 0.70-1 source record](https://deb.debian.org/debian/pool/main/m/moreutils/moreutils_0.70-1.dsc) lists the SHA-256 of the original archive pinned in `checksums`. The `ifne.c` header grants GPL-2.0-or-later and the archive includes `COPYING`. Offer this command only as an optional Wasm download through `pkg`, outside the app bundle, and provide corresponding source with the binary. Include the pinned archive, this patch and recipe, the exact BSD-3-Clause process overlay with its notice, shared build sources, and the applicable toolchain runtime notices and source under their terms. Follow the [maintainer's distribution guidance](https://github.com/holzschu/a-Shell-commands/pull/106#issuecomment-7692524970).
