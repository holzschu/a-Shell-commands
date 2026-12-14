# Perl 5.42.3 with fork and loadable WebAssembly extensions

This opt-in package runs under WasmKit with the a-Shell process overlay. The child in `tests/fork.pl` replaces its image with the registered native echo command. Its parent waits for that child. The example uses list-form exec. It does not exercise shell expansion, system, popen or Perl pipe operators.

## Build on Apple Silicon

Use Xcode command line tools, Homebrew coreutils, WASI SDK 34, Binaryen 133, wasm-tools and rustup with Rust 1.96.1 and the wasm32-wasip1 target. Point `WASI_SDK_PATH` at the SDK and `ASHELL_SOURCE` at an a-Shell checkout containing the commit in `rust-pkg/process-overlay-version`. Choose a new absolute output directory without spaces.

```sh
out="$HOME/build/perl-xs"
mkdir -p "$(dirname "$out")"
bash perl-xs/build.sh "$out"
```

An optional second argument names a cache of input archives. The script checks SHA-256 for [wasi-perl v0.1.0](https://github.com/ClayGendron/wasi-perl/releases/tag/v0.1.0) and its matching PyPI wheel. The pinned source manifest supplies checksums for Perl and the two CPAN archives. Cargo uses locked dependencies. The wheel supplies the library files. The script builds the interpreter from source, runs Asyncify before translating exception handling and applies the shared indexed fork profile.

## Run the example

Extract `perl-xs.tar.gz` into an empty directory visible to the worker. From that directory use an a-Shell build with indexed fork, native exec and the packaged echo command.

```sh
wasmkit perl-xs.wasm -I./lib -I. fork.pl
```

Expected output

```text
xs=42 pure=30
perl-child two words; $HOME
perl-parent
```

The simulator integration check supplied the same script with `-e` and the required modules in the preopened directory. The one-liner patch gives the source filter a duplicate of stdin to close because the worker has no /dev/null path. If stdin is closed, the filter tries an empty temporary file and needs a writable temporary directory. Native exec requires all three standard streams. Remove the unpacked bundle to uninstall it.

## Compile another extension

Run this from the source checkout after building the interpreter. Add the resulting directory to the guest include path with `-I`.

```sh
mkdir -p "$out/addons/Local"
cp perl-xs/tests/Late.pm "$out/addons/Local/"
bash perl-xs/compile-xs.sh "$out" Local::Late perl-xs/tests/Late.xs "$out/addons"
```

The pinned host xsubpp generates the bootstrap and XSUB bodies. Clang uses the target Perl headers and guest.h to compile them into `auto/Local/Late/Late.wasm`. The .pm calls `WasmXS::load(__PACKAGE__)`. The loader searches filesystem entries in @INC, validates the bytes in wasmi 2.0.6 and calls `boot_Local__Late`. Each registration installs a Perl XSUB with newXS. Calls dispatch through the extension's own Wasm function table. The instance survives until interpreter teardown. Replace a module between invocations.

The default bridge supports fixed signed IV arguments (up to 64) and one signed IV result, with prototypes disabled. For a byte-string module, follow tests/Bytes.xs and include bytes.h under `__wasm__`. Compile with `bash perl-xs/compile-xs.sh "$out" Local::Bytes perl-xs/tests/Bytes.xs "$out/addons"` and copy tests/Bytes.pm into the same Local directory as Late.pm. Each XSUB in that module accepts one byte string and returns one byte string, each at most 65536 bytes. The bridge copies input into guest memory and checks the returned offset and length before copying the result into a new Perl scalar. Embedded NULs are preserved.

The extension has private memory, no WASI imports and no access to host Perl pointers. Limits per extension include an 8 MiB file, 16 MiB linear memory, 256 registrations and 10 million fuel units per boot or call. Use trusted Perl scripts and modules. This is a local candidate, with no JIT or unsigned native loading.

Cpanel::JSON::XS is statically linked. Local::Late and Local::Bytes are separately compiled and interpreted at runtime. Stock DynaLoader still reports `Can't load module NewExtension, dynamic loading not available in this perl.` Arbitrary CPAN XS, native shared objects, shared SV pointers, mixed signatures and callbacks remain unsupported. A module using more Perl APIs needs corresponding value conversions and guest bindings before it can use this loader.
