# xxhsum for a-Shell

`xxhsum` computes xxHash checksums for files and standard input and verifies checksum manifests. This port builds only the CLI from xxHash 0.8.4. The upstream source patch baseline and port total are both zero files and zero changed lines.

## Build and test

Set `WASI_SDK_PATH` and `ASHELL_SOURCE` as described in the [shared WASI setup](../../rust-pkg/README.md#set-up-once). Use paths without whitespace. With Bash, make and wasm-tools available, build from the repository root:

```sh
bash ports/xxhsum/build.sh /tmp/xxhsum-build
```

The output directory must be new. It contains the verified release archive, build inputs, `xxhsum.wasm` and `SHA256SUMS`. For an offline rebuild, pass the verified archive as the second argument. Build again into a second new directory and compare the two `SHA256SUMS` files.

For a native control, extract the original archive, run `make xxhsum` in the extracted directory, and pass the absolute path to `sh ports/xxhsum/test.sh`. Run the same fixture with a process-enabled a-Shell integration build from a writable directory:

```sh
sh ports/xxhsum/test.sh wasmkit /path/to/xxhsum.wasm
```

The recipe uses the [shared WASI compiler environment](../../rust-pkg/README.md#cross-compile-with-configure-and-make) and passes the SDK's process sources and linker options to the upstream Makefile's final link. This makes relative paths resolve from the a-Shell working directory, including when a guest has only the root WASI preopen. The guest requires a WasmKitCommand host that supplies the SDK's cwd and file metadata imports. The smoke test checks known checksums for file and stdin input, successful manifest verification, and failure after the file changes. The upstream benchmark uses WASI SDK's emulated process clock, which measures elapsed time.

## Redistribution

`checksums` pins the archive for the [upstream v0.8.4 tag](https://github.com/Cyan4973/xxHash/tree/v0.8.4) at `c87183a77d67f7d37e3d2d1b7eaac5e7c695e4f0`. The CLI source headers and `cli/COPYING` document GPL-2.0-or-later. The root `LICENSE` supplies the BSD-2-Clause license for the linked xxHash library. Offer this command only as an optional Wasm download through `pkg`, outside the app bundle. Include the pinned archive, this recipe, shared build and process overlay sources with their notices, library notice, and applicable toolchain runtime notices and corresponding source with downloads under their terms.
