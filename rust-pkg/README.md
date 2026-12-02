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

## GNU coreutils process preview

The `ci/wasm-pkg-gnu-process` integration ref selects the GNU recipes. `process-overlay-version` pins the tested a-Shell integration commit that contains `wasm-process/`; qualify the upstream runtime pin before publishing this lane. It builds unmodified GNU coreutils 9.12 sources with pinned WASI SDK 34 and Binaryen 133 and uses the same catalog writer and installer as Rust. Catalog names are `gnu-ls`, `gnu-sort`, `gnu-env` and `gnu-timeout`. The GPL utilities stay in this artifact; none is bundled with the app or published in a release. The artifact's `sources/` directory contains the pinned upstream archive and COPYING, the exact BSD-licensed overlay and its LICENSE, and the build recipe. Roll back by running `pkg remove` for each installed name. Re-run with the same input and compare the catalog receipts and WASM bytes.

The GNU build uses `rust-pkg/gnulib-wasi.c` only in the package's private archive. It uses wasi-libc's locale names and UTC-only time handling, and does not invent a POSIX file-descriptor limit. The selected targets link without Gnulib's unrelated mount, account and networking fallback objects. The build retains `ls`'s error recovery by translating SDK `setjmp` exceptions to the current WebAssembly encoding, and uses Asyncify only for `timeout`'s `fork`/`exec` path. Use the process-aware `wasm` or `wasmkit` in a-Shell; the legacy `wasm3` engine does not implement these imports.

`build.py pack-wasm MODULE --name NAME --source CATALOG --provenance PINS.json` takes a prebuilt core module and appends it to the same catalog. It computes SHA-256 and size itself. Optional `--data-tree DIRECTORY` adds a separately hashed archive installed under `~/Documents/share/NAME`; `--launcher FILE` supplies a package-specific launcher. The installer refuses to overwrite an unrelated data directory and `pkg remove NAME` removes only the installed package's marked data tree. The provenance object records build inputs, not evidence of runtime behavior.

`build.py pack-data DIRECTORY --name NAME --source CATALOG --provenance PINS.json` uses the same archive and installer for packages with no executable or launcher. The private Zsh catalog includes the [optional interactive kit](zsh-kit.md), which is installed separately from Zsh and its completion data.

## Opt-in fork snapshot profile

See the [fork-profile README](fork-profile/README.md) for the producer command, exception modes, and regression checks.

## Zsh process preview

The `ci/wasm-pkg-zsh` branch selects `rust-pkg/zsh.sh` in the existing WASM pkg workflow. It builds the pinned, unmodified Zsh and ncurses releases against `process-overlay-version`. Binaryen emulates C function-pointer casts before Asyncify so ZLE can call completion hooks with the WASM ABI; the indexed snapshot profile runs afterward. Upstream `make install.fns` stages the functions, completions, and installable scripts as source, separate from the WASM binary. The data archive includes the Zsh, ncurses, and a-Shell process-overlay notices, plus the GPL v2 text for `_darcs`, whose original header and source are retained. The installed `zsh` launcher prepends the installed functions to `FPATH` and scripts to `PATH` using the current app container's `HOME`. It defaults to WasmKit; set `ASHELL_ZSH_ENGINE=wasm` for WebView. Run `pkg remove zsh` before upgrading an older package. Build success only proves an artifact exists; do not publish a package until both process-aware engines pass.

On Simulator, also run `dash accept-zsh-startup.sh wasm /absolute/path/to/zsh.wasm` and repeat with `wasmkit`, in separate fresh directories. Keep the app's `TERMINFO` directory available: the interactive terminfo lookup can exceed the WASI linker's default 64 KiB stack, and a fallback lookup without that preopen can hide the crash. This smoke test checks startup and does not qualify live ZLE editing or job control. Install `axe` and `gtimeout` on the Mac. With the Simulator's main app terminal focused and its WebView loaded, run `bash rust-pkg/accept-zsh-zle.sh SIMULATOR BUNDLE wasm ZSH.wasm RECEIPTS` and repeat with `wasmkit` in a fresh receipts directory. It edits a line with arrow and Backspace key events and checks the exact result, shell status, and stderr. Run `bash rust-pkg/accept-zsh-completion.sh SIMULATOR BUNDLE ENGINE CATALOG RECEIPTS` for each engine to exercise the installed launcher in an isolated home, verify the standard autoload functions, and send real Tab events for command and path completion.

Use `dash accept-zsh.sh wasm /absolute/path/to/zsh.wasm` from a fresh results directory on a process-aware a-Shell build. Repeat with `wasmkit` in a separate directory. The runner expects Zsh 5.9.2 and records stdout, stderr, and exit status for each `zsh -c` case, including exec replacement with a nonzero exit status. A desktop Zsh can check the fixture but cannot qualify either a-Shell engine. Interactive ZLE and foreground job control need a separate terminal check; this runner does not claim either.
