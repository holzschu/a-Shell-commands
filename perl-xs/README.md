# Perl 5.42.3 with fork, exec and loadable XS modules

This recipe builds an optional WASI command and two separate CPAN extensions. Perl loads each extension through XSLoader and DynaLoader. The Wasm module shares the interpreter's memory and function table. Install only modules you trust.

Use a build with [WasmKitCommand #17](https://github.com/holzschu/WasmKitCommand/pull/17) and its pinned [WasmKit #20](https://github.com/holzschu/WasmKit/pull/20). The fork and exec examples also need a registered echo command and the process worker in [a-Shell #1283](https://github.com/holzschu/a-shell/pull/1283).

## Build on Apple Silicon

Install Xcode command line tools, WASI SDK 34, Binaryen 133, wasm-tools and Rust 1.96.1 through rustup. Install Homebrew coreutils if your macOS does not provide `sha256sum`. Set `WASI_SDK_PATH` to the SDK and `ASHELL_SOURCE` to a [pinned upstream a-Shell checkout](../rust-pkg/README.md#set-up-once). Use a new absolute directory without spaces.

```sh
out="$HOME/build/perl-xs"
mkdir -p "$(dirname "$out")"
bash perl-xs/build.sh "$out"
```

The recipe selects the native compiler and uses `WASI_SDK_PATH` for the WebAssembly build. You can leave `CC`, `CPPFLAGS` and `CFLAGS` out of your build environment. On failure it names the build stage and shows the end of its log when one is available.

The optional second argument is a directory of cached downloads. The recipe checks the SHA-256 digests of [wasi-perl v0.1.0](https://github.com/ClayGendron/wasi-perl/releases/tag/v0.1.0) and its matching wheel. Its pinned source manifest supplies checksums for Perl and both CPAN archives. The wheel supplies library files. The build compiles Perl from source, replaces the static registrations of the two examples with the dlopen backend, runs Asyncify on the interpreter and applies the shared indexed fork profile.

## Install in Full or Mini

Transfer `perl-xs.tar.gz` and `addons.tar.gz` to an empty directory in Documents. Run these commands from that directory.

```sh
tar -xzf perl-xs.tar.gz
tar -xzf addons.tar.gz
wasmkit perl-xs.wasm -Iaddons -Ilib fork.pl
wasmkit perl-xs.wasm -Iaddons -Ilib exec.pl
```

The first script parses quoted CSV fields and round-trips them through JSON before fork, in the child and again in the parent. It checks the child's exit status. The second runs the registered echo command with literal arguments. Expected output from the two commands follows.

```text
PASS initial
PASS child
PASS parent
perl-child two words; $HOME
perl-parent
```

To check installation separately, move `addons/auto/Text/CSV_XS/CSV_XS.wasm` out of the directory and run the first script again. Loading Text::CSV_XS should fail. Put the file back and rerun the script without rebuilding Perl.

## Build another extension

[Build Text::CSV_XS from its CPAN archive in Full](full/README.md) using the installed Perl and LLVM commands. Mini can use the same installed files. For a host build, `compile-xs.sh` accepts a configured output directory, module name, XS version, absolute XS path and any additional C sources. Install the matching Perl files under `addons`. The build script shows both Text::CSV_XS 1.65 and Cpanel::JSON::XS 4.83, including the latter's additional C source.

The loader accepts the LLVM wasm32 `dylink.0` memory info record. Extensions must match this Perl ABI and use symbols exported by this command. Modules that require additional shared libraries, native code or unavailable system calls need more work. This is a process-lifetime loader. It does not unload modules, support nested loads during initialization or suspend a fork inside an XS call. A malformed module or an unresolved import can terminate the command.

## Distribution

The interpreter archive includes Perl's Artistic and GPL texts and notices for wasi-perl, the a-Shell overlay, bzip2 and zlib. Both example modules use Perl's terms. The add-on archive includes their notices, the Perl license texts and the MIT notice for the UTF-8 code in Cpanel::JSON::XS. Keep these notices, the matching sources, recipe and patches with any distribution.
