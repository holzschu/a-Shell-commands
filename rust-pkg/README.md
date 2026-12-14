# Rust CLI packages for a-Shell

The [WASM pkg workflow](../.github/workflows/wasm-pkg.yml) builds pinned Rust crates for `wasm32-wasip1` on a fresh Linux runner. `catalog.sh` is the batch entry point; `build.py`, ported from a-Shell commit `425fef598`, is the single-package entry point. Cargo uses the published lockfile and the pinned Rust toolchain. The `feat_wasm` feature selects the upstream WASI subset of uutils coreutils; it does not provide every native applet.

The workflow uploads a stock pkg catalog (`list`, `packages/`, `artifacts/`, and `receipts/`) on success. Each receipt records payload size and SHA-256. To verify reproducibility, rerun the same commit and compare the extracted catalogs. Build time and log paths are diagnostics, not catalog content.

| Package | WASI scope |
| --- | --- |
| `rust-numbat` | Expression and script modes; no Rustyline editing, live exchange-rate fetching, or plotting. |
| `rust-sd` | Regex and literal replacement with buffered WASI file I/O. |
| `rust-coreutils` | The upstream `feat_wasm` multicall set. |
| `rust-ast-grep` | Not published. [Pinned compiler probe](https://github.com/demrom/a-Shell-commands/actions/runs/45946705241) failed in `crossterm 0.29.0`: `E0432 unresolved import sys::position` and `E0425 cannot find function enable_raw_mode in module sys`. The CLI unconditionally pulls in terminal handling, LSP and dynamic loading. `wasm32-wasip1-threads` still has `target_os = "wasi"` and does not supply Crossterm's terminal backend. Prefer an iOS-native port for the existing CLI, or an upstream noninteractive WASI feature that gates these dependencies. |

Use `probe_ast_grep: true` on a manual workflow dispatch to retry that build. It reports failure and uploads the compiler log if the pinned CLI still cannot compile. The batch entry point accepts `ast-grep` as its optional third argument for the same probe.

Download the catalog artifact from the fork, then serve the extracted directory over HTTP. For Simulator, bind locally; a physical phone needs a reachable address. No release, public server, or app change is needed.

```sh
gh run download RUN_ID -R OWNER/a-Shell-commands -n wasm-pkg-COMMIT-ATTEMPT -D catalog
python3 -m http.server 8793 --bind 127.0.0.1 --directory catalog
```

In a-Shell mini or full with WasmKit:

```sh
export PKG_SERVER=http://127.0.0.1:8793
pkg install rust-sd
printf 'alpha beta\n' | rust-sd beta gamma
pkg remove rust-sd
```

The `rust-` prefix avoids native commands. The installer checks the WASM hash, installs an explicit `wasmkit` launcher, and writes a stock pkg removal receipt. For an upgrade, run `pkg remove` before installing changed bytes. Check the command itself after installation: stock `pkg` can print `Done` even when a package installer returns a failure.

To build one package locally with the pinned toolchain and target already installed:

```sh
uv run rust-pkg/build.py sd --version 1.0.0 --bin sd --name rust-sd --source /tmp/wasm-pkg-catalog
```

`--git` takes a public repository and a full commit SHA as `--version`. An optional `--server` fixes the download base URL; by default the installer uses `PKG_SERVER` so the catalog can be relocated. Other build languages can emit the same pkg layout without changing the app.

The sd patch replaces mmap with buffered I/O only on WASI and retains the original temporary-file replacement path. WASI Preview 1 lacks chmod: that replacement uses the host's default permissions, not the original file mode. WASI catalog entries target files, stdio and CPU workloads; do not infer network, process creation, or threading support from a successful compile.

## Build a C command that forks

From the repository root, run `bash rust-pkg/build-fork.sh tool.wasm tool.c`. The output must be new. The script accepts one or more C sources, WASI object files or static archives. Avoid input paths or file names starting with `@`, which Clang may read as response files. GNU Make uses the same script to link GNU `timeout` from the objects and libraries selected by Automake.

### Set up once

Set `WASI_SDK_PATH` to WASI SDK 34 and put Binaryen 133's `wasm-opt` on PATH or set `WASM_OPT` to its path. Install the Rust toolchain named in `rust-pkg/rust-toolchain-version` with rustup. The build reads the process library directly from the commit in `rust-pkg/process-overlay-version`. Set `ASHELL_SOURCE` to an a-Shell checkout containing that commit, or fetch it into the same directory the CI workflow uses.

```sh
git init process-overlay
git -C process-overlay fetch --depth=1 https://github.com/demrom/a-shell.git "$(cat rust-pkg/process-overlay-version)"
```

The linker routes `chmod` and `fchmod` to the optional `ashell_v1` imports `process_chmod_at` and `process_fchmod`. A program that uses either call needs a matching process host. Permission changes through a path require a readable target beneath a granted directory and iOS or macOS 26 or newer. File descriptors must carry permission to change metadata.

### Try it

```sh
bash rust-pkg/build-fork.sh pipe.wasm rust-pkg/fork-profile/pipe.c
```

Copy `pipe.wasm` to a writable directory in an a-Shell integration build that supports indexed workers and the `ashell_v1` process imports. From that directory run the following.

```sh
chmod +x pipe.wasm
wasmkit ./pipe.wasm
```

Expect `fork/exec pipe passed` and exit status 0. The child redirects stdout to a pipe and runs the same module again with `execv`. The parent checks the byte and the exit status from the replacement. This checks WASM-to-WASM execution. Launching a native command requires additional runtime support.

Run `bash rust-pkg/check-build-fork.sh` with a host C compiler and `wasm-tools` installed. It checks the pipe with stdin and stdout closed, repeatable builds, output protection and imports. The build applies Asyncify and indexes the result for a fresh worker. Use this recipe when the child calls `exec` to run a WASM command after `fork`, as in the pipe example. It requires a reachable `fork` call and does not support WebAssembly exceptions or general POSIX `fork` semantics. Plain WASI Preview 1 lacks the process imports.

## GNU coreutils process preview

The `ci/wasm-pkg-gnu-process` integration ref selects the GNU recipes. `process-overlay-version` pins the tested a-Shell integration commit that contains `wasm-process/`; qualify the upstream runtime pin before publishing this lane. It builds unmodified GNU coreutils 9.12 sources with pinned WASI SDK 34 and Binaryen 133 and uses the same catalog writer and installer as Rust. Catalog names are `gnu-ls`, `gnu-sort`, `gnu-env` and `gnu-timeout`. The GPL utilities stay in this artifact; none is bundled with the app or published in a release. The artifact's `sources/` directory contains the pinned upstream archive and COPYING, the exact BSD-licensed overlay and its LICENSE, and the build recipe. Roll back by running `pkg remove` for each installed name. Give `gnu-coreutils.sh` a new work directory on each run. It reads the pinned commit even if the checkout has local edits. Compare the catalog receipts and WASM bytes between runs.

The GNU build uses `rust-pkg/gnulib-wasi.c` only in the package's private archive. It uses wasi-libc's locale names and UTC-only time handling, and does not invent a POSIX file-descriptor limit. The selected targets link without Gnulib's unrelated mount, account and networking fallback objects. The build retains `ls`'s error recovery by translating SDK `setjmp` exceptions to the current WebAssembly encoding, and uses Asyncify only for `timeout`'s `fork`/`exec` path. Use the process-aware `wasm` or `wasmkit` in a-Shell; the legacy `wasm3` engine does not implement these imports.

`build.py pack-wasm MODULE --name NAME --source CATALOG --provenance PINS.json` takes a prebuilt core module and appends it to the same catalog. It computes SHA-256 and size itself. The provenance object records build inputs, not evidence of runtime behavior.

## Opt-in fork snapshot profile

See the [fork-profile README](fork-profile/README.md) for the producer command, exception modes, and regression checks.
