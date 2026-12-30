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

## Cross-compile with configure and make

In Bash, source `wasi-env.sh` from this checkout after the [one-time setup](#set-up-once). Choose a fresh build directory. Use absolute paths without whitespace for the Autoconf tools and inputs. The example uses an out-of-tree build.

```bash
pkg=/path/to/a-Shell-commands/rust-pkg
src=/path/to/upstream-source
build=$(mktemp -d)
(
    cd "$build" || exit
    source "$pkg/wasi-env.sh" "$build" || exit
    "$src/configure" --host="$ASHELL_WASI_HOST"
    make
)
```

The script selects the SDK 34 Preview 1 compiler and binutils, exports the overlay directory and host triplet, and sets `CPPFLAGS` and `LIBS` for the overlay headers and wasi-libc emulation libraries. The overlay comes from `process-overlay-version` in the named app checkout. Add project flags after sourcing. Keep cross-compile cache answers in the recipe that needs them, with a comment naming the implementation exercised by the final link. For example, GnuPG enables its pipe-agent path with fork and waitpid answers, while Coreutils leaves the generic fork probe to configure. Use the project's native compiler settings for any build-time tools and supply `--build` via its `config.guess` when needed.

For a fork/exec program, use the project's object or archive targets and pass the program's objects and static dependencies to `build-fork.sh`. The script adds the pinned overlay implementation, process linker wrappers, Asyncify and the fork index. Pass application objects before the archives that satisfy their symbols. For package output, give the resulting module to [the catalog writer](#gnu-coreutils-process-preview). Source this environment in a fresh build directory on each run. Its overlay snapshot is local to that directory.

Run `bash rust-pkg/check-wasi-env.sh` with Autoconf, Make, a host C compiler and wasm-tools available. The probe configures a WASI process header and clock library, compiles through Make, then validates the linked module and checks its process imports.

## Link a command that uses POSIX spawn

Use the same compiler and process overlay when a command launches children with `posix_spawn()` or `posix_spawnp()`.

```bash
bash rust-pkg/build-fork.sh --spawn tool.wasm tool.c
```

The spawn mode accepts C sources, WASI objects and archives just like the indexed mode. It links the overlay's spawn, wait, pipe and descriptor support. A caller of `posix_spawnp()` imports `ashell_v1.process_spawn_at` for image lookup and `process_spawn` for the registered-command fallback. The output requires an a-Shell process host, and the build needs only the WASI SDK and the overlay checkout. Asyncify, the fork index, Binaryen and Rust are unnecessary for this mode. Programs without process imports, such as xxhsum, can use the SDK environment and let the upstream build system link the Wasm module directly.

## Build a C command that forks

From the repository root, run `bash rust-pkg/build-fork.sh tool.wasm tool.c`. For commands with large stack frames, pass `--stack-size=131072` before the output path to reserve 128 KiB instead of the default 64 KiB. The output must be new. The script accepts one or more C sources, WASI object files or static archives. Avoid input paths or file names starting with `@`, which Clang may read as response files. GNU Make uses the same script to link GNU `timeout` from the objects and libraries selected by Automake.

### Set up once

Set `WASI_SDK_PATH` to WASI SDK 34 and put Binaryen 133's `wasm-opt` on PATH or set `WASM_OPT` to its path. Install the Rust toolchain named in `rust-pkg/rust-toolchain-version` with rustup. The build reads the process library directly from the commit in `rust-pkg/process-overlay-version`. Set `ASHELL_SOURCE` to a checkout of `holzschu/a-shell` containing that commit, or fetch it into the same directory the CI workflow uses.

```sh
git init process-overlay
git -C process-overlay sparse-checkout set wasm-process
git -C process-overlay fetch --depth=1 https://github.com/holzschu/a-shell.git "$(cat rust-pkg/process-overlay-version)"
git -C process-overlay checkout --detach FETCH_HEAD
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

The `ci/wasm-pkg-gnu-process` integration ref selects the GNU recipes. `process-overlay-version` pins the merged upstream revision that supplies `wasm-process/`. It builds unmodified GNU coreutils 9.12 sources with pinned WASI SDK 34 and Binaryen 133 and uses the same catalog writer and installer as Rust. Catalog names are `gnu-ls`, `gnu-sort`, `gnu-env` and `gnu-timeout`. The GPL utilities stay in this artifact; none is bundled with the app or published in a release. The artifact's `sources/` directory contains the pinned upstream archive and COPYING, the exact BSD-licensed overlay and its LICENSE, and the build recipe. Roll back by running `pkg remove` for each installed name. Give `gnu-coreutils.sh` a new work directory on each run. It reads the pinned commit even if the checkout has local edits. Compare the catalog receipts and WASM bytes between runs.

The GNU coreutils build uses `rust-pkg/gnulib-wasi.c` only in the package's private archive. It uses wasi-libc's locale names and UTC-only time handling, and does not invent a POSIX file-descriptor limit. The selected targets link without Gnulib's unrelated mount, account and networking fallback objects. The build retains `ls`'s error recovery by translating SDK `setjmp` exceptions to the current WebAssembly encoding, and uses Asyncify only for `timeout`'s `fork`/`exec` path. Use the process-aware `wasm` or `wasmkit` in a-Shell; the legacy `wasm3` engine does not implement these imports.

## Build Bash and Zsh locally

Use a clean checkout of this repository and run the commands below from its root in Bash. You need a host C toolchain, GNU Make, Bison, Git, curl, tar with gzip and xz support, patch, shasum, jq, rustup, and uv with Python 3.12 or later available. Install [WASI SDK 34.0](https://github.com/WebAssembly/wasi-sdk/releases/tag/wasi-sdk-34) and [Binaryen 133](https://github.com/WebAssembly/binaryen/releases/tag/version_133) for your host. Use absolute paths without whitespace for the checkout, tools, and build directories. The build downloads the pinned source archives and uses Cargo and uv for host tools.

On macOS, use host `tic` and `infocmp` from ncurses 6.6 for Zsh. If you installed ncurses 6.6 with Homebrew, put it first on PATH with `export PATH="$(brew --prefix ncurses)/bin:$PATH"`. Check both with `tic -V` and `infocmp -V`. The macOS system `tic` 6.0 can fail when it reads the 6.6 terminfo database.

```bash
export WASI_SDK_PATH=/absolute/path/to/wasi-sdk-34.0
export WASM_OPT=/absolute/path/to/binaryen-133/bin/wasm-opt
export CARGO_BUILD_JOBS=2
rustup toolchain install "$(cat rust-pkg/rust-toolchain-version)" --profile minimal --no-self-update

work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-shells.XXXXXXXX")
overlay="$work/process-overlay"
pin=$(cat rust-pkg/process-overlay-version)
git init "$overlay"
git -C "$overlay" sparse-checkout set wasm-process
git -C "$overlay" fetch --depth=1 https://github.com/holzschu/a-shell.git "$pin"
git -C "$overlay" checkout --detach FETCH_HEAD
```

The overlay checkout must be clean and at the pinned commit for Zsh. Keep it outside the recipe checkout. The recipes check the SHA-256 of GNU Bash 5.3, Zsh 5.9.2, and ncurses 6.6 against the pins in [gnu-bash.sh](gnu-bash.sh) and [zsh.sh](zsh.sh). From the same directory and shell, run Bash first and then Zsh.

```bash
bash rust-pkg/gnu-bash.sh "$work/bash-catalog" "$work/bash-build" "$overlay/wasm-process" "$pin"
bash rust-pkg/zsh.sh "$work/zsh-catalog" "$work/zsh-build" "$overlay/wasm-process" "$pin"
```

Each catalog contains a receipt and a module named by its SHA-256. Use the receipt to find the module, and use the catalog inspector to check the packaged files.

```bash
(
    set -e
    for shell in bash zsh; do
        catalog="$work/$shell-catalog"
        uv run rust-pkg/build.py inspect-catalog "$catalog"
        digest=$(jq -er '.sha256' "$catalog/receipts/$shell.json")
        printf '%s\n' "$catalog/artifacts/$digest.wasm"
    done
)
```

Use a fresh `work` directory for another build. The [Linux CI workflow](../.github/workflows/wasm-pkg.yml) selects Bash on `ci/wasm-pkg-bash` or `upstream/bash-wasi` when `rust-pkg/gnu-bash.sh` is present. It selects Zsh on `ci/wasm-pkg-zsh` when both `rust-pkg/zsh.sh` and `rust-pkg/zsh-kit.sh` are present.

### Run the modules in a-Shell

Copy the two catalog modules into a writable a-Shell directory as `bash.wasm` and `zsh.wasm`. In that directory on a process-enabled a-Shell build with indexed WasmKit fork support, check the versions and run a command in each shell.

```sh
wasmkit ./bash.wasm --version
wasmkit ./zsh.wasm --version
wasmkit ./bash.wasm -c 'echo bash-local'
wasmkit ./zsh.wasm -f -c 'echo zsh-local'
```

## GNU Bash process preview

The recipe builds the pinned GNU Bash 5.3 archive out of tree and compares the build sources with a fresh extraction carrying the same packaged patch before packing. Its cross-build choices are SDK 34's allocating `getcwd` and plain SJLJ (not `sigsetjmp`), two forced standard/upstream header sets for the fallback objects, and an opt-in WASI CRT entry for Bash's `main` with `envp`. Compile guest objects with `-fsanitize-coverage=trace-pc` and the shared overlay with `ASHELL_WASI_SIGNAL_SAFEPOINTS` for directed INT and TERM; the overlay itself is not instrumented. Binaryen `-O2` before Asyncify keeps the interpreter frames within WasmKit's limit. The standard-EH fork profile runs Asyncify before EH translation, as described in [fork-profile/README.md](fork-profile/README.md). All GPL payloads and corresponding source stay in the package catalog, not the app bundle. This build enables job control and leaves Readline disabled. Qualify `set -m`, Ctrl-Z, `bg`, and `fg` against the matching process-aware runtime; the configure option alone does not establish terminal behavior.

When ordinary Bash execution finds no command and the active PATH includes the exact absolute directory `$APPDIR/bin`, the guest tries that bundle path through `execve`. The process host verifies the exact bundled placeholder and command registration. File tests and `type` still use filesystem metadata. A missing registration preserves the usual command-not-found path, including any shell handler.

From the corresponding source archive, stage the untouched `tests/posixpat.tests` and `tests/posixpat.right` in a fresh receipts directory for each engine. Run `dash bash-accept.sh wasm PATH_TO_INSTALLED_BASH` and `dash bash-accept.sh wasmkit PATH_TO_INSTALLED_BASH` with an external watchdog. Compare the package payload SHA-256 with the receipt before the matrix. Copy each engine's receipts to the host and run `sh bash-accept.sh --check` from that directory to assert exact stdout, stderr and statuses. A native Bash run checks the oracles only; it does not qualify an interpreter or worker.

`build.py pack-wasm MODULE --name NAME --source CATALOG --provenance PINS.json` takes a prebuilt core module and appends it to the same catalog. It computes SHA-256 and size itself. Optional `--data-tree DIRECTORY` adds a separately hashed archive installed under `~/Documents/share/NAME`; `--launcher FILE` supplies a package-specific launcher. The installer refuses to overwrite an unrelated data directory and `pkg remove NAME` removes only the installed package's marked data tree. The provenance object records build inputs, not evidence of runtime behavior.

`build.py pack-data DIRECTORY --name NAME --source CATALOG --provenance PINS.json` uses the same archive and installer for packages with no executable or launcher. The private Zsh catalog includes the [optional interactive kit](zsh-kit.md), which is installed separately from Zsh and its completion data.

`uv run rust-pkg/build.py inspect-catalog CATALOG` verifies every package receipt against the catalog and its payloads before emitting the CI summary. Run `bash rust-pkg/check-catalog.sh NEW_ABSOLUTE_WORK_DIRECTORY` to exercise the inspection CLI with generated catalogs.

## Existing port baseline

The table counts tracked upstream patch files and their added/deleted lines on the named PR heads before and after the SDK change. To reproduce a row, list the files applied by the recipe at its commit and pipe each `git show COMMIT:path/to/file.patch` to `git apply --numstat`. Sum the additions and deletions separately. The metric includes patched build-system files and bundled dependency patches; custom shims, build-script edits, generated files and patches already in source archives are outside the count.

| Port | Local PR head used as baseline | Patch files and lines before | Patch files and lines after | Build foundation |
| --- | --- | --- | --- | --- |
| Bash #100 | `4d164c6` | 0 (+0/−0) | 1 (+101/−10) | Shared packer and fork indexer; release build uses an envp shim, signal safepoints and standard EH. |
| Zsh #101 | `ea454af` (build at `53e1b7c`) | 0 (+0/−0) | 0 (+0/−0) | Shared packer and fork indexer; release build adds function-pointer cast emulation for ZLE and uses numeric EH. |
| GnuPG #106 | `94a8b0a` | 2 (+47/−93) | 2 (+49/−97) | The shared SDK links both commands. The patches select the Assuan pipe agent and restrict the private key directory to its owner. |
| Lynx #107 | `7498df5` | 2 (+25/−1) | 2 (+25/−1) | Already calls the shared indexed linker; patches route HTTPS through an indexed curl child and restrict unsupported commands. |
| Perl #108 | `a2224b0` | 2 (+28/−43) | 2 (+28/−43) | Shared fork indexer in standard EH mode; the wasi-perl recipe owns linker symbol exports and the XS loader. |
| GNU timeout #105 | `95035e7` | 0 (+0/−0) | 0 (+0/−0) | Coreutils uses the shared SDK environment and passes Automake's link inputs to the indexed linker. |

| New utility | Pristine upstream | Port patch files and lines | Build foundation |
| --- | --- | --- | --- |
| ifne (moreutils 0.70) | 0 (+0/−0) | 1 (+25/−20) | Shared `build-fork.sh --spawn`; the patch replaces the fork/exec call with `posix_spawnp()` and file actions. |
| xxhsum (xxHash 0.8.4) | 0 (+0/−0) | 0 (+0/−0) | Shared compiler and emulation flags with the upstream Makefile's stock link. |

Earlier experiments are a separate comparison. The native GnuPG worker at `b2cb911` used 5 patch files (+34/−40). Lynx's external navigation experiment at `8bca1c4` used 2 (+47/−1). The earlier Perl XS experiment at `18b1f32` used 1 (+8/−0). Those changes predate this SDK consolidation.

The `rust-pkg/gnulib-wasi.c` and `.h` entries on the stacked Bash, Zsh, GnuPG, Lynx and Perl branches match the blobs inherited from #99 (`605d028`). Coreutils compiles the single Gnulib implementation into its private archive. The other recipes keep their own build requirements and use the shared tools where shown.

## Opt-in fork snapshot profile

See the [fork-profile README](fork-profile/README.md) for the producer command, exception modes, and regression checks.

## Bash bookmarks and startup files

Run `pkg remove bash` before upgrading a previous catalog installation. Use the packaged `bash` launcher or copy `bash-launcher.sh` to `~/Documents/bin/bash` and make it executable. With a pkg receipt the launcher prefers `bash.wasm3`. For manual installs it uses the newer of `bash.wasm` and `bash.wasm3`, preferring `bash.wasm3` on a tie. It snapshots `showmarks` at startup. Try `cd ~group`, `jump cloud` or `jump "my project"`. Bash keeps its directory stack and user names ahead of bookmarks. Interactive Bash looks for `~/Documents/.bashrc` if `~/.bashrc` is missing. An explicit `--rcfile` or `--norc` still takes precedence.

Run `sh accept-bash-bookmarks.sh wasmkit /absolute/path/to/bash.wasm` to check a test snapshot and startup files in a temporary home.

## Zsh process preview

With a pkg receipt the launcher prefers `zsh.wasm3`. For manual installs it uses the newer of `zsh.wasm` and `zsh.wasm3`, preferring `zsh.wasm3` on a tie. It uses `~/Documents/.zshrc` when present if `ZDOTDIR` is unset and there are no Zsh startup files in the home directory. To try an installed function, run `autoload -Uz is-at-least` followed by `is-at-least 5.9 "$ZSH_VERSION" && print OK`. To enable Zsh completion in the current session, run `autoload -Uz compinit && compinit -D`.

The package launcher takes a snapshot of `showmarks` at startup. Use `cd ~shortcuts`, `jump cloud` or `jump "my project"`. Zsh runs `cd` in the current shell, so `cd -` returns to the previous directory. Restart Zsh after adding, moving or removing a bookmark in a-Shell. The snapshot grants no extra file access. A file bookmark cannot be used as a directory.

The launcher passes the list as data. It does not create environment variables named after bookmarks. Zsh uses its own named directories, including with `-f`, and keeps an explicit `cloud` override. Use `jump` for names outside Zsh's tilde syntax. As with `showmarks`, entries must fit on one line and names cannot contain the separator `: `. To launch the module directly from Dash with the same snapshot, run `ASHELL_ZSH_BOOKMARKS="$(showmarks)" wasmkit ./zsh.wasm`.

After installing the package, run `dash accept-zsh-cloud.sh` to check the override. With `shortcuts`, `cloud` and an existing directory bookmark named `project`, run `dash accept-zsh-bookmarks.sh project`. The test leaves the bookmarks unchanged.

The [local recipe](#build-bash-and-zsh-locally) builds the pinned Zsh and ncurses releases against `process-overlay-version`. A small Zsh patch keeps ZLE input on the terminal descriptor and sends prompts and redraws to terminal stderr for a-Shell’s split streams. Binaryen emulates C function-pointer casts before Asyncify so ZLE can call completion hooks with the WASM ABI; the indexed snapshot profile runs afterward. Upstream `make install.fns` stages the functions and completions as source, separate from the WASM binary. The data archive includes the Zsh, ncurses, and a-Shell process-overlay notices, plus the GPL v2 text for `_darcs`, whose original header and source are retained. The catalog's `sources/` also includes the pinned a-Shell overlay archive. The installed `zsh` launcher prepends the installed functions to `FPATH` and scripts to `PATH` using the current app container's `HOME`. It defaults to WasmKit; set `ASHELL_ZSH_ENGINE=wasm` for WebView. Run `pkg remove zsh` before upgrading an older package. Build success only proves an artifact exists; do not publish a package until both process-aware engines pass.

On Simulator, also run `dash accept-zsh-startup.sh wasm /absolute/path/to/zsh.wasm` and repeat with `wasmkit`, in separate fresh directories. Keep the app's `TERMINFO` directory available: the interactive terminfo lookup can exceed the WASI linker's default 64 KiB stack, and a fallback lookup without that preopen can hide the crash. This smoke test checks startup and does not qualify live ZLE editing or job control. Install `axe` and `gtimeout` on the Mac. With the Simulator's main app terminal focused and its WebView loaded, run `bash rust-pkg/accept-zsh-zle.sh SIMULATOR BUNDLE wasm ZSH.wasm RECEIPTS` and repeat with `wasmkit` in a fresh receipts directory. It edits a line with arrow and Backspace key events and checks the exact result, shell status, and stderr. Run `bash rust-pkg/accept-zsh-completion.sh SIMULATOR BUNDLE ENGINE CATALOG RECEIPTS` for each engine to exercise the installed launcher in an isolated home, verify the standard autoload functions, and send real Tab events for command and path completion.

Use `dash accept-zsh.sh wasm /absolute/path/to/zsh.wasm` from a fresh results directory on a process-aware a-Shell build. Repeat with `wasmkit` in a separate directory. The runner expects Zsh 5.9.2 and records stdout, stderr, and exit status for each `zsh -c` case, including exec replacement with a nonzero exit status. A desktop Zsh can check the fixture but cannot qualify either a-Shell engine. Interactive ZLE and foreground job control need a separate terminal check; this runner does not claim either.
