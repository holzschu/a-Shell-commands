# Fork post-link tools for the Full SDK

Run the SDK launcher after the fork-profile link has produced a raw Preview 1 command.

```sh
sdk="$HOME/Library/ashell-posix-sdk"
sh "$sdk/tools/ashell-postlink" "$raw" "$out"
```

`RAW` and `OUT` are filesystem paths. `OUT` must be a new file in an existing directory. The caller should pass a fresh output path and handle any replacement of an existing compiler output after success. The launcher optimizes and applies Asyncify to `ashell_v1.process_fork`, then indexes the Asyncified file with the same fork profile as [build-fork.sh](../build-fork.sh). It uses Full's `sh`, `wasmkit`, `mkdir`, `rm`, `rmdir` and `link`. Both guests run offline. The output directory must support hard links. Failures before publication leave the destination untouched. Two calls targeting the same new file can publish at most one result.

The SDK tools use the WASI Preview 1 ABI. The optimizer itself requires standard Wasm exception instructions for its C++ runtime. The launcher produces the existing default fork profile, with the same guest feature restrictions as `build-fork.sh`.

## Build and compare

Build on a packaging host with WASI SDK 34.0, CMake, Ninja, Bash, jq, wasm-tools and the pinned Rust toolchain with `rust-docs` and `wasm32-wasip1`. Build inputs are fetched and checked on the packaging host.

```sh
export WASI_SDK_PATH=/absolute/path/to/wasi-sdk
export ASHELL_SOURCE=/absolute/path/to/a-shell
bash rust-pkg/device-postlink/build.sh /absolute/path/to/new-build-dir
bash rust-pkg/device-postlink/check.sh /absolute/path/to/new-check-dir \
  /absolute/path/to/new-build-dir/payload/tools/wasm-opt.wasm
```

The check uses native Binaryen 133, Wasmtime 51 and wasm-tools 1.263.0 on PATH. It captures the actual raw linker output of the pipe fixture, validates and compares the indexed SDK output with the native pipeline, and verifies that the launcher rejects an optimizer error, an indexer error, existing destinations and one of two concurrent writers. It also runs the pipe fixture compiled as a native POSIX program and saves the expected stdout. Omit the last argument to check the launcher and WASI indexer with the native optimizer while the standalone optimizer is being built.

[Binaryen 133](https://github.com/WebAssembly/binaryen/releases/tag/version_133) supplies desktop tools and a Node build. The Node release uses `NODERAWFS`, shared memory and legacy exception instructions. The SDK build compiles the stock `wasm-opt` target with WASI SDK 34.0 and standard EH. The patch forces one worker on Preview 1 and disables optional fuzz statistics, which require `flock`. The build checks that the optimizer uses Preview 1 imports and validates both guest modules. [Standalone Binaryen discussion](https://github.com/WebAssembly/binaryen/issues/5206)

## SDK and Full integration

- The packaging step merges `payload/tools/` and `payload/licenses/postlink/` into the SDK staging tree before generating the SDK checksums and archive. Preserve `tools/ashell-postlink`, `tools/wasm-opt.wasm` and `tools/ashell-fork-profile.wasm` together. The driver invokes the launcher by absolute path through `sh`. Existing SDK rollback restores the previous version of the tools with the rest of the overlay.
- The verification workflow builds the candidate and compares it against native Binaryen and the native indexer. Before staging the tools in Full, retain the provider SHA-256, size and comparison output. On Full, run `wasmkit "$sdk/tools/wasm-opt.wasm" --version`, then launch post-link with the saved `raw.wasm` and compare the result to `host.wasm`. Repeat in the same shell after a rejected input. Run the new output on Full and Mini, compare stdout to `pipe.expected`, require status 0 and compare the installed module hashes. Measure time and peak memory in Full on the actual fork fixture and on a real fork consumer.
- In Full 1302 on an iPhone, the standalone Binaryen 133 optimizer and the WASI indexer produced the same pipe fixture as the macOS pipeline (SHA-256 `21a82247be63120f250ec3a5a31baa895fc489643e719c2d87d5ee539d524ff8`). The same file passed in Mini on the simulator. For this self-exec test, run `chmod 700 pipe.wasm` and `wasmkit ./pipe.wasm` from its directory. When invoked with an absolute path, the child failed at `execv` and the test returned 6.
- Full 1304 also compiled the fixture on the iPhone with `ASHELL_POSIX_PROFILE=fork clang pipe.c -o pipe.wasm`. Running `wasmkit ./pipe.wasm` printed `fork/exec pipe passed` and returned 0.

## Redistribution

Binaryen 133 is Apache-2.0. Its FP16 dependency is MIT. The build disables LLVM DWARF and stages the Binaryen, FP16, WASI SDK runtime and Rust crate notices alongside the tools. The WASI SDK runtime uses wasi-libc and LLVM's compiler-rt, libc++, libc++abi and libunwind. The locked Rust dependencies offer MIT or Apache-2.0 terms, with a Zlib license for foldhash. Rust's shipped library copyright index covers its own linked code. The [BSD-3-Clause license](../fork-profile/LICENSE) covers the a-Shell fork indexer and `ashell-postlink`. Keep `licenses/postlink/ashell.txt` with both tools when redistributing the SDK.
