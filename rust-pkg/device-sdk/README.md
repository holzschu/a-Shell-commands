# a-Shell Full process SDK overlay

The overlay supplies Preview 1 headers, static process libraries and linker response files for Full's `llvm-22` package. It depends on the stock Full sysroot's libc, compiler runtime, emulation libraries and setjmp library. The legacy and modern EH variants use the same overlay archives.

## Build and verify

Use Bash, WASI SDK 34.0, bsdtar, gzip and shasum. Set `ASHELL_SOURCE` to an a-Shell Git checkout containing the commit in `rust-pkg/process-overlay-version`. The output directory must already exist.

```sh
WASI_SDK_PATH=/path/to/wasi-sdk ASHELL_SOURCE=/path/to/a-shell \
  bash rust-pkg/device-sdk/build.sh /path/to/output
```

The build produces `ashell-posix-sdk.tar.gz` and `ashell-posix-sdk.tar.gz.sha256`. The archive contains `MANIFEST` with the process ABI and source revisions, `SHA256SUMS` for the installed payload, and licenses. Its source inputs are the pinned a-Shell `wasm-process/` sources (BSD-3-Clause), this repository's `rust-pkg/root.c` (BSD-3-Clause) and `rust-pkg/permissions.c` (0BSD). The builder uses the WASI distribution as a build input and copies no WASI sysroot, compiler runtime or tooling into the overlay.

`check-build.sh RELEASE_ARCHIVES_DIR OUTPUT_DIR` compares builds produced with different umasks, verifies both levels of checksums, and compiles and links C consumers with the legacy and modern Full sysroot archives in that directory. It requires wasm-tools and Wasmtime. It also checks the pinned tty bridge's import and 44-byte wire layout. The spawn and fork probes retain their existing import requirements. `check-install.sh RELEASE_ARCHIVES_DIR SDK_ARCHIVE_OR_LOCAL_CATALOG` runs the pinned Full app's `Resources/bin/pkg` in a temporary home. Set `ASHELL_SOURCE` to the same Git checkout for both checks. Before uploading either artifact, the workflow links unmodified Samurai 1.3 against the packaged SDK and tests the final catalog on both LLVM variants. The overlay pin must include `posix_spawn_file_actions_addopen` for this check to pass.

- `ashell-posix-sdk` contains the checked tarball and its SHA-256 sidecar for release packaging.
- `llvm-22-catalog` contains the local package list, installer, removal script, SDK pin and tarball. Extract it into `Documents/llvm-22-catalog` in Full so the file `list` is directly inside that directory. Run the following in Full with network access for the stock LLVM sysroot.

```sh
PKG_SERVER="file://$HOME/Documents/llvm-22-catalog/" pkg install llvm-22
cat "$HOME/Library/ashell-posix-sdk/MANIFEST"
```

Check the manifest's `process_overlay` against the workflow revision. The installer can fail even if `pkg` prints `Done`. This catalog uses the repository pin. The Samurai and fork checks below need additional components.

## Qualify the Samurai 1.3 spawn consumer

Both workflows qualify their final SDK tarball with `check-samurai.sh RELEASE_ARCHIVES_DIR SDK_ARCHIVE`. The helper checks `samurai-1.3.tar.gz` against `ports/full-source/checksums` before extracting it. Place a copy of the source tarball in the release archives directory for offline use. The helper downloads the pinned release when the tarball is absent.

```sh
WASI_SDK_PATH=/path/to/wasi-sdk bash rust-pkg/device-sdk/check-samurai.sh \
  /path/to/llvm-release-archives /path/to/ashell-posix-sdk.tar.gz
```

For an already unpacked, unmodified Samurai 1.3 source tree, run the underlying probe directly. Verify the SDK archive against its SHA-256 sidecar before running the qualification.

```sh
WASI_SDK_PATH=/path/to/wasi-sdk bash rust-pkg/device-sdk/check-build.sh \
  --samurai /path/to/llvm-release-archives /path/to/ashell-posix-sdk.tar.gz \
  /path/to/samurai-1.3
```

The check verifies the archive payload, builds Samurai with the SDK's public headers and `spawn.rsp`, and validates the linked Wasm with wasm-tools on both Full sysroots. Samurai's `build.c` calls `posix_spawn_file_actions_addopen` to redirect child stdin from `/dev/null`. The basic spawn check can pass with an SDK that lacks this API. The Samurai qualification exits nonzero if either variant fails. A pass establishes compile and link compatibility. Running jobs in Full requires a separate runtime check.

## Include verified post-link tools locally

Use the `payload` directory from the [post-link producer](../device-postlink/README.md) after its comparison checks pass. Retain the provider verification output and a trusted SHA-256 inventory stored outside the payload. The inventory lists every file in `licenses/postlink/` and `tools/` in C sort order, with paths relative to `payload`. For example, from a Bash shell in the verified payload directory:

```sh
export LC_ALL=C
find licenses/postlink tools -type f | sort | while IFS= read -r file; do
  shasum -a 256 "$file"
done > /path/to/verified-postlink.sha256
```

Pass the verified payload and inventory to the optional local build. Use a separate output directory so each flavor retains its own archive and sidecar.

```sh
bash rust-pkg/device-sdk/build.sh /path/to/with-postlink \
  /path/to/payload /path/to/verified-postlink.sha256
bash rust-pkg/device-sdk/check-install.sh /path/to/llvm-release-archives \
  /path/to/ordinary/ashell-posix-sdk.tar.gz /path/to/with-postlink/ashell-posix-sdk.tar.gz
```

The optional build verifies the copied files against the inventory and adds them to the SDK's own `SHA256SUMS`. Stage the resulting archive with the same catalog command. Package updates and rollback move the tools and notices with their matching SDK generation. The archive workflow builds the ordinary SDK. The post-link workflow builds a separate SDK with the verified tools, tests installation and rollback, then qualifies the same tarball with Samurai. Both checks use both sysroots. A manual run of `Device fork post-link tools` saves the checked catalog as `llvm-22-fork-catalog`. Pull request runs only verify it. Extract the artifact and run `shasum -a 256 -c ashell-posix-sdk.tar.gz.sha256` in its `sdk/` directory. The archive and checksum in that directory are the release inputs. The installer requires the [BSD-3-Clause notice](../fork-profile/LICENSE) for the indexer and launcher at `licenses/postlink/ashell.txt`.

## Stage a local catalog

Use the verified output directory from the build check or the unpacked Actions artifact. The destination must be a new directory. Choose an absolute path without spaces for stock `pkg`.

```sh
bash rust-pkg/device-sdk/stage-catalog.sh /path/to/verified-output /path/to/local-catalog
PKG_SERVER=file:///path/to/local-catalog/ pkg install llvm-22
```

The staging command uses the root `packages/llvm-22` installer and `uninstall/llvm-22` removal script. The generated catalog includes the scripts and `sdk/llvm-22`, which pins the SDK archive's SHA-256 and location. Full verifies the SDK overlay and checks that the removal script matches the SHA-256 embedded in its installer before activation. When changing the removal script, update the expected removal-script SHA-256 in the installer in the same commit. Full still selects its LLVM sysroot from the existing 0.1 release according to its EH mode. Mini skips installation.

## Activate or roll back a release

Full installs the checked SDK with `pkg install llvm-22` from the default catalog. For a new SDK generation, publish the checked tarball and sidecar together as release assets. Use a distinct release tag for each SDK generation and keep prior assets available for rollbacks. The Actions artifact is the handoff to the release owner.

Run the same staging command with the actual published HTTPS tarball URL as a third argument. The command checks the published bytes against the checked archive before generating `sdk/llvm-22`. Copy the generated `sdk/llvm-22` to the repository root to activate the SDK generation in the default catalog. Verify with `check-install.sh --default RELEASE_ARCHIVES_DIR PUBLISHED_SDK_ARCHIVE` to run the pinned app's `pkg` against the full catalog with controlled downloads.

If the separate SDK download is unavailable, run `ASHELL_LLVM_STOCK_ONLY=1 pkg install llvm-22` in Full to install or repair the stock sysroot while keeping any installed SDK generations. The package still verifies the LLVM archive and removal script. Run `pkg install llvm-22` again to install the overlay once the SDK is available. A normal installation stops if the SDK download or verification fails.

Before running `pkg remove llvm-22` or invoking the installed script with `--sdk-only` or `--rollback`, check `~/Documents/.pkg/llvm-22` and `~/Library/.llvm-22-files`. Both must be nonempty regular files. Check each path with `test -f "$path" && test -s "$path" && test ! -L "$path"`. The SHA-256 of the installed removal script must match `uninstall/llvm-22` in the updated catalog. Do not run the script until these checks pass. The old script ignores both options and deletes the entire shared sysroot.

If either path is a symlink or another non-regular entry, stop. The installer refuses to overwrite it. Inspect the entry and move it to an unused backup path before attempting repair. For a missing or empty file or an outdated script, wait for the updated catalog, run `ASHELL_LLVM_STOCK_ONLY=1 pkg install llvm-22` and repeat all checks before continuing. Older versions of `pkg` can discard the script even when removal fails.

To revert the first SDK release, run `sh "$HOME/Documents/.pkg/llvm-22" --sdk-only` on Full while its SDK-aware removal receipt is installed. This removes both SDK generations and keeps the sysroot. Keep the inventory-aware installer and removal script. Use `ASHELL_LLVM_STOCK_ONLY=1 pkg update llvm-22` for later sysroot updates without the SDK. Restoring the old removal script would delete unrelated files under `~/Library/usr`. If you have an earlier SDK release pin, restore that pin and run `pkg update llvm-22` instead.

The stock sysroot lives in `~/Library/usr`. Updates unpack it privately, keep shared directories in place, and roll back the LLVM paths they changed if an extraction or replacement command fails. The current overlay lives in `~/Library/ashell-posix-sdk`. An update retains its immediate predecessor, and reinstalling identical bytes preserves that predecessor. Run `sh "$HOME/Documents/.pkg/llvm-22" --rollback` to restore the previous overlay once. Run the same script with `--sdk-only` to remove both overlays and keep the stock sysroot. `pkg remove llvm-22` removes both overlays and the base payload recorded at installation.

A forced quit can stop the shell before it can restore a partially updated sysroot. The next install or removal leaves `~/Library/.llvm-22.lock` intact because it can also belong to a running update. Wait for any active operation. After a forced quit, restart Full, move the entire lock directory to an unused backup path and run `pkg install llvm-22` from the same catalog. Keep the backup until you have checked the installation. Reinstalling restores the catalog version. It cannot reconstruct an interrupted rollback history.

## Driver interface

Resolve `sdk="$HOME/Library/ashell-posix-sdk"`. Compile ordinary inputs with the stock clang options. For process-aware inputs, use `-I"$sdk/include" "@$sdk/posix-compile.rsp"` on the clang compile command. Apply those flags consistently to all translation units in a process-aware build. The driver decides which link mode the application needs.

| Mode | Link response file | Output |
| --- | --- | --- |
| Ordinary | `ordinary.rsp` (empty) | Stock WASI Preview 1 command |
| Spawn | `spawn.rsp` | Process-enabled command without a fork snapshot |
| Fork | `fork.rsp` | Raw fork/exec command for the subsequent Asyncify and indexing stage |

Append `-L"$sdk/lib" "-Wl,@$sdk/MODE.rsp"` to the clang link command. For a direct wasm-ld invocation, pass `-L"$sdk/lib" "@$sdk/MODE.rsp"` together with the normal CRT, sysroot and compiler runtime arguments. If a driver needs arbitrary paths containing commas, pass the response file directly to wasm-ld. A C input that uses `setjmp` with WASI SDK 34 also needs the compiler's `-mllvm -wasm-enable-sjlj` flag.

```sh
sdk="$HOME/Library/ashell-posix-sdk"
clang -I"$sdk/include" "@$sdk/posix-compile.rsp" -c main.c -o main.o
clang main.o -L"$sdk/lib" "-Wl,@$sdk/spawn.rsp" -o main.wasm
```
