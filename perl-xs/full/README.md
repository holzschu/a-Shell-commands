# Build Text::CSV_XS from source in a-Shell Full

This recipe builds Text::CSV_XS 1.65 for the **WASI Perl 5.42.3** command with dynamic linking. Build with Full's native `perl`, `clang` and `wasm-ld`, then run the installed module with `wasmkit` and the matching `perl-xs.wasm` bundle. Full's native Perl 5.34.0 supplies ExtUtils::ParseXS 3.43, the generator used by `xsubpp`. Its Darwin `Config` and `XSLoader` describe the native interpreter. Use the staged WASI headers and typemap for the module, and the bundle's `XSLoader` for loading it.

## Stage inputs on the Mac

From the commands checkout, set `perl_build` to the output of the dynamic Perl build. It must contain `perl-xs.tar.gz` and the configured `wasi-perl-0.1.0/build/target` tree that produced it. Choose a new transfer directory.

```sh
perl_build=/absolute/path/to/the/existing/perl-build
transfer=/tmp/full-csv-xs-input
mkdir "$transfer"
sh perl-xs/full/stage-sdk.sh "$perl_build" "$transfer/perl-sdk"
cp perl-xs/full/build-text-csv-xs.sh perl-xs/full/smoke-csv.pl "$transfer/"
cp "$perl_build/perl-xs.tar.gz" "$transfer/"
```

`stage-sdk.sh` stages Perl's top-level `CORE` headers, including the generated `config.h`, the target's `lib/ExtUtils/typemap` and the `recipes/include` compatibility headers, including the process overlay's `sys/wait.h`. Keep this SDK with its interpreter build. The [pinned CPAN archive](https://www.cpan.org/authors/id/H/HM/HMBRAND/Text-CSV_XS-1.65.tgz) must match SHA-256 `4f0c16457c87def295a994e9c4ba397a8baafad96cefaf2d61483125f90ff974` from the wasi-perl source manifest. The build verifies its own copy before extraction.

Text::CSV_XS and the Perl headers use Perl's terms. The staged SDK also contains wasi-perl compatibility headers under Apache-2.0 and the a-Shell process overlay's `sys/wait.h` under BSD-3-Clause. The script replaces the two build-host compiler paths in `config.h` with `clang -E` and stages the license files. Keep the corresponding upstream sources and license notices with any redistribution.

## Build and load in Full

Install the stock `llvm-22` package in Full, then put the transfer directory directly under the app's local `Documents` folder. Use the same `perl-xs.tar.gz` as on the Mac, with a WasmKitCommand build that supports `library_open` and `library_symbol`.

```sh
work="$HOME/Documents/full-csv-xs-input"
curl --fail --location --show-error --silent --retry 2 https://www.cpan.org/authors/id/H/HM/HMBRAND/Text-CSV_XS-1.65.tgz -o "$work/Text-CSV_XS-1.65.tgz"
tar -xzf "$work/perl-xs.tar.gz" -C "$work"
sh "$work/build-text-csv-xs.sh" "$work/perl-sdk" "$work/Text-CSV_XS-1.65.tgz" "$work/csv-xs"
wasmkit "$work/perl-xs.wasm" "-I$work/csv-xs/lib" "-I$work/lib" "-I$work/lib/wasm32-wasi" "$work/smoke-csv.pl"
```

Expected output from the last command

```text
PASS: Text::CSV_XS 1.65 loaded and parsed CSV
```

The recipe uses `$HOME/Library/usr` as Clang's sysroot and `$HOME/Library/usr/lib/clang/22` as its resource directory. `clang --version` reported 22.1.8 on Full. The SDK supplies `include/wasm32-wasip1/stdio.h` under the sysroot and `include/float.h` under the resource directory.

During a successful build in Full, Perl's `Cwd` printed `/bin/pwd: command not found` twice. Verify the `Installed Text::CSV_XS 1.65` line and the separate smoke result. The builder resolves relative arguments from the initial working directory before its first `cd`.

Full's MakeMaker 7.62 looks for a native `CORE` directory. Its generated Makefile reached bmake with the staged `CORE` on Full, where running a recipe failed with `/bin/sh: command not found`. The build calls `ExtUtils::ParseXS->process_file` with the staged typemap and `linenumbers => 0`, equivalent to `xsubpp -nolinenumbers -typemap …/perl-sdk/typemap CSV_XS.xs`.

The build unsets Full's `CCC_OVERRIDE_OPTIONS` inside the build shell and uses the WASI Perl recipe's `wasm32-wasip1`, compatibility include and SJLJ flags. It passes `VERSION` and `XS_VERSION` as `1.65` and compiles with `-fPIC -fvisibility=default`. `wasm-ld --shared --unresolved-symbols=import-dynamic --no-entry --export=boot_Text__CSV_XS` emits the `dylink.0` module, which imports the interpreter's memory, table and Perl API.

The install is `csv-xs/lib/Text/CSV_XS.pm` and `csv-xs/lib/auto/Text/CSV_XS/CSV_XS.wasm`. Pass that `lib` as `-I` to use it. The source, generated C and object stay under `csv-xs/build` for inspection. Each build reserves a new output directory and publishes `lib` after both files are ready. A rerun against that directory is refused. Choose a fresh output directory to rebuild. Remove the owned `csv-xs` directory to uninstall it.

## Verify on the Mac

Run the host check with native Perl, `wasm-tools` and the built WASI SDK. It verifies staging, validates the side module and its loader contract, rejects a bad archive and compares two clean installs byte for byte using absolute and relative arguments.

```sh
scratch=$(mktemp -d)
sh perl-xs/full/check.sh "$perl_build" "$scratch/check"
```

The default compiler and linker come from `wasi-perl-0.1.0/build/tools/wasi-sdk` in the Perl build. `CC`, `LD`, `WASI_SYSROOT` and `WASI_RESOURCE_DIR` select alternate host tools and headers. With a scratch extraction of the app's `llvm-22` SDK archive, use `WASI_SYSROOT=/path/to/extraction/usr` and `WASI_RESOURCE_DIR=/path/to/extraction/usr/lib/clang/22` to check against Full's headers using the host compiler.

Set `WASMKIT_RUNNER` to the macOS command host `Runner` from the matching WasmKitCommand checkout's `tests/worker-descriptors.sh` fixture to also run `smoke-csv.pl`. The check first supplies the `.pm` alone and expects the loader to report a missing loadable object. It then supplies the compiled install and checks that Perl loaded the `.wasm` and parsed quoted CSV fields.
