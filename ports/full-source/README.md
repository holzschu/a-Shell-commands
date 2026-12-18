# Upstream source fixtures for Full

These inputs isolate four builds for a clean Full profile. Stage the verified source archives and the smoke inputs in a writable directory. Run each build in a fresh extraction. Keep the existing [xxhsum](../xxhsum/README.md) and [ifne](../ifne/README.md) host recipes available for comparison.

## Source and notices

On the staging host, set `fixtures` to the absolute path of this directory and run the following in a fresh scratch directory.

```sh
curl -fLSs -o xxhash-0.8.4.tar.gz https://codeload.github.com/Cyan4973/xxHash/tar.gz/refs/tags/v0.8.4
curl -fLSs -o moreutils-0.70.tar.xz https://deb.debian.org/debian/pool/main/m/moreutils/moreutils_0.70.orig.tar.xz
curl -fLSs -o samurai-1.3.tar.gz https://github.com/michaelforney/samurai/releases/download/1.3/samurai-1.3.tar.gz
curl -fLSs -o yaml-0.2.7.tar.gz https://github.com/yaml/libyaml/releases/download/0.2.7/yaml-0.2.7.tar.gz
shasum -a 256 -c "$fixtures/../xxhsum/checksums" &&
    shasum -a 256 -c "$fixtures/../ifne/checksums" &&
    shasum -a 256 -c "$fixtures/checksums"
```

Check for four `OK` lines before extracting with `tar -xf`. The integrity pins cover 1,950,729 bytes of source archives. Copy the archives or their fresh extractions, `samurai-job/`, both YAML files, `test-libyaml.sh`, and the two existing CLI test scripts to the Full workspace. Preserve executable modes and the upstream directory layouts. The LibYAML release asset includes executable `configure`, `Makefile.in` and the Libtool helpers.

| Archive | Bytes | Pin and applicable notices |
| --- | ---: | --- |
| xxHash 0.8.4 | 1,167,538 | Existing repository pin. The CLI headers and `cli/COPYING` grant GPL-2.0-or-later. The linked hash implementation uses the root BSD-2-Clause `LICENSE`. |
| moreutils 0.70 | 81,848 | [Debian orig archive SHA-256](https://deb.debian.org/debian/pool/main/m/moreutils/moreutils_0.70-1.dsc). `ifne.c` grants GPL-2.0-or-later and the archive carries `COPYING`. |
| Samurai 1.3 | 33,562 | [Homebrew source SHA-256](https://github.com/Homebrew/homebrew-core/blob/HEAD/Formula/s/samurai.rb). Keep the complete upstream `LICENSE`, including Forney's ISC terms, the Apache-2.0 Ninja attribution, and the MIT notices for Myrddin-derived code and musl-derived `tree.c`. |
| LibYAML 0.2.7 | 667,781 | [Upstream release asset SHA-256](https://api.github.com/repos/yaml/libyaml/releases/tags/0.2.7). Root `License` supplies the MIT notice for the library and reformatter source. Preserve the release's generated build helpers and their own notices. |

Distribute `xxhsum` and `ifne` only as optional Wasm packages outside the app bundle, with corresponding source, build inputs and notices as described in their existing port READMEs. Keep the runtime and process overlay notices with any resulting packages under their terms.

## Full build and smoke commands

Use the integrated Full compiler and SDK. Each build command below runs in the named source tree. Run the existing CLI tests from a writable directory and pass absolute test and executable paths. The snippets use `wasmkit` to exercise the process-enabled launcher. For extensionless output, use `mv` to give the module a `.wasm` suffix before the smoke command.

- **xxhsum**, `xxHash-0.8.4`.

Full 1302 ships BSD make 20200606. The upstream `Makefile` uses GNU conditionals and includes `build/make/multiconf.make`, which uses GNU `eval` and `call`. The other Makefiles in the release build tests. The release's CMake build uses its own rules.

For the phone build, stage the optional GNU Make 4.4.1 guest as `gnu-make.wasm` next to the extracted source tree. Run these commands from the staging directory. The hash command registered in Full is `md5`. The process clock library supplies `clock()` for the CLI's benchmark objects.

```sh
root=$PWD
export MAKE_TMPDIR=.
cd xxHash-0.8.4
wasmkit "$root/gnu-make.wasm" -j1 SHELL=dash CC=clang HASH=md5 EXT=.wasm LDLIBS=-lwasi-emulated-process-clocks xxhsum
sh /path/to/xxhsum/test.sh wasmkit "$PWD/xxhsum.wasm"
```

The original Makefile compiled seven objects and linked the CLI on an iPhone. The resulting Wasm had SHA-256 `b8ce84de99de5f7133aeab2faebb72585775c51efa639dea2740169b2d5244d7`. The four CLI checks cover file and stdin hashing, a matching manifest and a modified file. The earlier direct Clang build below has a different checksum.

The existing optional port recipe is in catalog commit `7aef84413a371f2b30a67c0da29d7b10f6ed2178`. It selects the registered `sh` and lets `posix_spawnp` resolve native commands. It pins an older overlay without `posix_spawnattr_setsigmask`. The current LLVM 22 SDK exports that function. GNU Make's configure detects it and its job launcher then supplies `POSIX_SPAWN_SETSIGMASK` even for an empty mask. That flag skips the SDK's registered-native fallback on an image lookup miss, so GNU Make cannot reach registered `sh` and `clang` through that path. When adapting the existing recipe to the current SDK, set `ac_cv_func_posix_spawnattr_setsigmask=no` for GNU Make's configure and verify `USE_POSIX_SPAWN` is defined and `HAVE_POSIX_SPAWNATTR_SETSIGMASK` is undefined. Qualify version output, shell expansion and the build above in Full before adding the package to the catalog.

Keep GNU Make (GPL-3.0-or-later) as an optional Wasm package outside the app bundle, with corresponding source, build scripts, patches and license notices for Make and its linked dependencies.

- **ifne**, `moreutils-0.70`.

```sh
ASHELL_POSIX_PROFILE=fork clang ifne.c -o ifne.wasm
```

Run `sh /path/to/ifne/test.sh wasmkit /path/to/ifne.wasm`. Pristine `ifne.c` takes the `fork` path on nonempty input, redirects stdin using `pipe` and `dup2`, calls `execvp`, and returns the status from `waitpid`. The existing test covers both conditional modes, more than a pipe buffer of data, cwd, environment, arguments, status 23 and a missing command. The source passed all six checks natively. The existing `rust-pkg/build-fork.sh` built it unpatched with Binaryen 133, and `wasm-tools validate` accepted the result with `process_fork` and Asyncify exports. The SDK's `fork.rsp` also linked the pristine source before post-processing. Full 1304 compiled and post-processed the original source on iPhone. The first two cases passed. The third failed at native `cat` with an extra pipe descriptor still open.

For the pristine fork/exec regression, copy `test-ifne-fork.sh` and the Full-built `ifne.wasm` into a writable directory in each app. Use a Full or Mini build with the process-enabled `wasmkit` runtime and its matching worker with the EOF fix. Run the same command in both profiles from that directory.

```sh
pkg install coreutils
dash ./test-ifne-fork.sh "$HOME/Documents/bin/coreutils.wasm3" wasmkit "$PWD/ifne.wasm"
```

The [catalog installer](../../packages/coreutils) verifies the release asset `coreutils.wasm` and installs it as `coreutils.wasm3` alongside a launcher script. The regression copies the image to `./coreutils.wasm` in its scratch directory and sets its executable bit for guest `execvp`. The relative path selects that Wasm image, whose `cat` applet reads the pipe to EOF. The test requires exit 0 and byte-for-byte stdout equality for 159,754 bytes, including a NUL and a final line without a newline.

To compare host runtimes, pass each launcher in place of `wasmkit` and use a clean environment and a deadline. Use the same guest files for both runs. The following example uses GNU `timeout` on the host.

```sh
dash ./test-ifne-fork.sh /absolute/path/to/coreutils.wasm \
    env -i "$(command -v timeout)" -k 2s 15s /absolute/path/to/run-before /absolute/path/to/ifne.wasm
dash ./test-ifne-fork.sh /absolute/path/to/coreutils.wasm \
    env -i "$(command -v timeout)" -k 2s 15s /absolute/path/to/run-after /absolute/path/to/ifne.wasm
```

- **Samurai**, `samurai-1.3`.

```sh
ASHELL_POSIX_PROFILE=spawn make
```

From the directory containing a fresh copy of `samurai-job/`, set `samu` to the absolute Wasm path.

```sh
(
set -e
printf 'parent stdin must stay unread\n' > parent-stdin
rc=0
wasmkit "$samu" -C samurai-job -j1 fails > failed-job.log 2>&1 || rc=$?
test "$rc" -eq 1
grep -F "job failed with status 23" failed-job.log
test ! -e samurai-job/output.txt
wasmkit "$samu" -C samurai-job -j1 < parent-stdin > job.log
diff samurai-job/input.txt samurai-job/output.txt
grep -Fx 'child stderr' job.log
)
```

On macOS, `make LDLIBS= samu` built the stock sources (macOS has no separate `librt`) and the same smoke ran by calling the native executable directly. `build.c`'s normal job path calls `posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)`, closes the read end in the child, duplicates the write end to stdout and stderr, and calls `posix_spawn` with `/bin/sh -c`. Job output comes back through `poll` and the job status through `waitpid`. It also uses a signal pipe, `fcntl(F_SETFD, FD_CLOEXEC)`, and `sigaction`. Avoid the `console` pool in this smoke because upstream bypasses `addopen` and the output redirections for it. `-C` calls parent `chdir` in `os-posix.c` and the child must inherit cwd. Samurai 1.3 takes no spawn-time chdir action. The baseline SDK's `spawn.rsp` linked a simple upstream-overlay spawn control, but Samurai stopped at the missing `addopen` declaration with the SDK's headers. See the transfer example below for the SDK with `addopen`.

- **LibYAML**, `yaml-0.2.7`.

Stage `gnu-make.wasm` next to the extracted source tree and copy [tools/make](tools/make) into a `tools` directory beside it. Use a staging path without spaces. The launcher passes the absolute guest path through GNU Make's recursive `MAKE` variable. Run the following in a fresh Dash session with the Full LLVM SDK installed.

```sh
chmod +x tools/make
export PATH="$PWD/tools:$PATH"
cd yaml-0.2.7
./configure --host=wasm32-wasi
make
```

The launcher selects GNU Make for this session and passes `SHELL=dash` to recursive builds. It leaves the bundled BSD make in place. Exit the session to restore the usual command lookup. Both steps returned 0 on the iOS Simulator in a Full integration build. Autoconf selected `cc`, `ar`, `ranlib` and the bundled `ld` without overrides. The bundled BSD make failed to build `am--depfiles` during configure. With GNU Make and no shell override, the Worker could not launch the app's absolute `bin/sh` path.

The Full and Mini simulator runs used the same 297,407-byte `tests/example-reformatter` module, SHA-256 `4ee03e8a96e005fe4563285f75770d9b38e3e88faf5c316fd32641df97fe3c21`. It reproduced valid YAML byte for byte and returned 1 for the malformed input in both apps. The source archive was unmodified. These results used the updated Worker, shell, `expr` and `sed` frameworks. The physical iPhone build remains unverified.

The generated `config.sub` canonicalizes the host to `wasm32-unknown-wasi`. Expect configure to report cross compilation, a static library, and the SDK compiler, archiver and ranlib. It tries `wasm32-wasi-gcc` and then `gcc` before `cc`. If it selects the wrong compiler, retry from a fresh extraction with `CC=cc` appended. For failed SDK archive tool lookups, append `AR=ar` or `RANLIB=ranlib` as needed. The release includes the generated build scripts and needs no regeneration.

For comparison, BSD make 20260912 rejected the GNU `ifeq` conditional in the generated top-level Makefile. The [BSD make 20200606 source](https://www.crufty.net/ftp/pub/sjg/old/bmake-20200606.tar.gz) routes only dot-prefixed conditionals to its conditional parser. To check BSD make separately, configure a fresh tree with GNU Make first. From another session with the original PATH, try the two individual targets below. The Full simulator result above covers the GNU Make build.

```sh
make -C src libyaml.la
make -C tests example-reformatter
```

After either build succeeds, run `mv tests/example-reformatter tests/example-reformatter.wasm`. Run each case separately from the staged fixture directory, substituting the absolute path of the new module. Require its `PASS` line and status 0. The script prints the guest exit status and keeps each case's stdout and stderr. Use a fresh staging directory or keep the previous logs before repeating a case.

```sh
dash ./test-libyaml.sh valid wasmkit /absolute/path/to/example-reformatter.wasm
dash ./test-libyaml.sh malformed wasmkit /absolute/path/to/example-reformatter.wasm
```

Use a 90-second job deadline for configure and for each make invocation and 15 seconds per guest case. Cancel the specific stalled job before retrying and keep its last output. The BSD smoke builds eight library objects and one CLI. It needs a working `/bin/sh` for configure and Libtool, shell utilities including `sed` and `awk`, and discoverable SDK commands `cc`, `ld`, `ar`, and `ranlib`.

On macOS with WASI SDK 35 and BSD make 20260912, a restricted PATH without `gcc` selected `cc`, `ar`, and `ranlib` with the stock configure command. Libtool required an `ld` entry. With `ld` mapped to `wasm-ld` and `dd`, `cmp`, `file`, `nm`, and `objdump` absent from PATH, Libtool used Sed to truncate binary pipes and the two subdirectory builds produced a Wasm module. Wasmtime 51 passed both smoke cases. The inspected Full bundle registers the SDK tools and exposes non-executable placeholders for them in its app `bin` directory. The first Full run stopped before compiler discovery and the BSD subdirectory builds.

## Build metrics

Manual commands count top-level build invocations after extraction. Recipe lines are physical lines of the existing port's `build.sh` or of the Full build snippet above. Flags and overrides count explicit arguments that select compiler, output or target settings, excluding the Make goal and C filename. Those in parentheses are app-specific build overrides. Shared host setup, acquisition, extraction, smoke tests and packaging are outside these counts. There is no existing repository recipe for the two added ports. The Full column describes the proposed integrated build, with its remaining gaps above.

| Build | Manual commands before → Full | Explicit flags or overrides before → Full (app-specific) | Recipe lines before → Full | Patched files and line changes before → Full |
| --- | ---: | --- | ---: | --- |
| xxhsum | 1 → 1 | Host: 5 (`CPPFLAGS`, `LDFLAGS`, `LDLIBS`); Full: 6 (serial GNU Make, shell, compiler, cache hash, Wasm suffix and WASI clock library) | 29 → 1 | 0 → 0 |
| ifne | 1 → 1 | Host: 1 (`--spawn` in the recipe); Full: 2 (`-o` and the fork profile) | 24 → 1 | 1 file, +25/−20 → 0 |
| Samurai | — → 1 | Full: 1 (the spawn profile) | — → 1 | — → 0 |
| LibYAML (GNU Make) | — → 2 | Full: 1 (`--host`) after staging the launcher | — → 2 | 0 → 0 |
| LibYAML (BSD smoke) | — → 3 | Full: 1 (`--host`; tool overrides if discovery fails) | — → 3 | — → 0 |

For a clean build, the verified xxHash make logged seven compiler steps and one link, native ifne used one compile-and-link driver call, and native Samurai logged thirteen compiler steps and one link. The earlier LibYAML top-level build completed the library and eleven upstream CLIs. These are host observations from 2026-12-16. Record Full command output, child statuses and the built module checksums separately on the phone.

## Integration results

With Full at `862769ae` on the iOS 26.5 Simulator, the existing `xxhsum` and spawn-based `ifne` recipes passed all four and six checks respectively. The host-built LibYAML reformatter preserved the valid input and rejected the malformed input with status 1.

The earlier Full run of pristine `ifne` failed when it tried to execute native `cat` with an extra pipe descriptor after `dup2`. Closing the descriptor in a diagnostic copy let native `cat` start, but the stream stopped at 159,744 of 159,755 bytes.

On 2026-12-17, the macOS launchers exercised pristine `ifne` and the catalog Wasm `cat` with identical guest files. The old runtime emitted all 159,754 bytes and remained blocked until the 15-second deadline (exit 124). The runtime with the descriptor handoff fix (`dba27c9` in WasmKitCommand) emitted the same bytes and exited 0. `cmp` matched both outputs to the input. The open writer kept the old child from seeing EOF after it received the data. The Full and Mini commands above are the in-app reproduction steps.

## Transfer a command from Full to Mini

This example requires the integration SDK with `posix_spawn_file_actions_addopen` and the matching runtime. The SDK pinned to upstream `bd91d1c` lacks that action. The checks below used an SDK built from `c293a4d` and apps built from `35a01c429`.

Build Samurai in Full as shown above. Copy the resulting `samu` to a fresh directory as `samu.wasm`. Copy [build.py](../../rust-pkg/build.py) and [rust-toolchain-version](../../rust-pkg/rust-toolchain-version) into a new subdirectory named `cli`. From the parent directory, install pure Python wheels next to the script. This keeps the packaging tools out of Full's shared Python environment. Mini only needs the finished catalog.

```sh
python3 -B -m pip install --only-binary=:all: --platform any --target cli --no-compile typer==0.16.1 click==8.1.8 rich==14.3.4
```

The iPhone test used dependencies copied into `cli` with Click 8.2.1. The command above uses Click 8.1.8 because Full's Rasterio excludes 8.2.x. On macOS, Python 3.13 with Full's pip 24.3.1 produced a byte-identical catalog with these wheels. Installing them directly from PyPI on the iPhone still needs verification.

Run these commands in the directory containing `samu.wasm`. Record the compiler and overlay you actually used in `samu.json`.

```sh
cat > samu.json <<'JSON'
{
  "source": "samurai-1.3.tar.gz",
  "source_sha256": "1bc020a9e133432df51911ac71cc34322f828934d9a2282ba2916d88c15976af",
  "compiler": "Full 1304 Clang 22.1.8",
  "overlay": "c293a4d558c62a89e3887cd052ab777bca7148f0",
  "command": "ASHELL_POSIX_PROFILE=spawn make"
}
JSON
python3 -B cli/build.py pack-wasm samu.wasm --name phone210-samu --source catalog --provenance samu.json
python3 -B cli/build.py inspect-catalog catalog
```

Copy the entire `catalog` directory and a fresh `samurai-job` directory to the same parent directory in Mini. Keep the source and notices listed above with any redistribution. From that parent directory in either app, install the package from the local catalog. Use a directory path without spaces.

```sh
PKG_SERVER="file://$PWD/catalog/" pkg install phone210-samu
sha256 "$HOME/Documents/bin/phone210-samu.wasm3"
```

Compare the digest with the output of `inspect-catalog` before running the installed command. The first job deliberately exits with 23. Samurai should report that status and return 1, then build the next target successfully.

```sh
(
set -e
samu="$HOME/Documents/bin/phone210-samu"
rc=0
"$samu" -C samurai-job -j1 fails > failed-job.log 2>&1 || rc=$?
test "$rc" -eq 1
grep -F 'job failed with status 23' failed-job.log
test ! -e samurai-job/output.txt
printf 'parent stdin must stay unread\n' > parent-stdin
"$samu" -C samurai-job -j1 < parent-stdin > job.log
diff samurai-job/input.txt samurai-job/output.txt
grep -Fx 'child stderr' job.log
)
```

Use `pkg remove phone210-samu` to uninstall it.

## Full 1305 and Mini results

Full 1304 on an iPhone compiled unmodified Samurai 1.3 with its Makefile and xxHash 0.8.4 with `ASHELL_POSIX_PROFILE=spawn clang -O2 xxhash.c cli/*.c -o xxhsum.wasm`. That build could not find the compiler through GNU Make. A later iPhone build compiled xxHash with its original Makefile as described above.

Full 1305 packaged both commands on the iPhone. The same catalog installed in Full on the phone and Mini on the simulator without rebuilding either app. Both apps ran the generated launchers, passed all four xxhsum checks and ran the two Samurai jobs above. The installed files matched the compiler outputs byte for byte. Samurai opened `/dev/null` directly from the app in this build. Full 1304 had required an extra Worker launcher.

| Command | Bytes | SHA-256 |
| --- | ---: | --- |
| Samurai | 120393 | `a9ae474aa6ecd98bfa335603f05058e2ad341791f5bfdb2bb1bac770a58df171` |
| xxhsum | 131506 | `6b2eab901d2e9ebc4dae138ef1b888ca5ed8fa12f434c6afb76bbf0d8662526c` |

In an independent run, pristine `ifne` compiled on the phone with the fork profile. With the catalog Wasm `cat`, Full 1305 on iPhone and Mini on the simulator both transferred all 159,754 bytes and exited 0. On macOS, the previous runtime delivered the bytes but timed out waiting for EOF. WasmKitCommand `dba27c9` releases the extra writer after the child takes its descriptors. The native `cat` path still rejects the extra descriptor left open by `ifne` after `dup2`.

LibYAML generated a byte-identical 485,873-byte `configure.lineno` on the phone after the sed fix. Full 1307 found the C compiler and accepted C11, but `configure` exited 127 when it tried to run `./config/config.sub`. A `cd` inside a command substitution had left the parent shell in `config`.

Full 1308 used Dash `9f615bc` to restore the caller's directory. One run stopped logging at the Makefile include check. On a fresh run, the unmodified `./configure --host=wasm32-wasi` reported `arm-apple-darwin27.2.0` for the build system and `wasm32-unknown-wasi` for the host. It found sed, grep, ranlib and ar. The last logged check was parsing nm output. The shell reported `nm: not found`. Neither a successful configure exit nor a LibYAML build on the phone has been verified.

Full 1310 on the iPhone passed the small Autoconf and BSD Make fixture. LibYAML generated all four Makefiles and `include/config.h`, then exited 1 during dependency tracking. The first command substitution inside a here-document took the output redirect intended for `cat`. The resulting `config.status` lacked the assignment to `MAKE` and tried to run `-f` as a command.

With Dash `adf77ad`, Mini on the simulator ran the original LibYAML here-document that writes `INIT-COMMANDS` with fixed inputs. The output included `MAKE="make"` and matched all 5,453 bytes from desktop Dash. This check covers the shell fragment. A complete LibYAML build on the iPhone is still unverified.

## Installing from a trial catalog

In the simulator, Full installed the SDK with post-link tools from a separate HTTPS catalog using `pkg`. I built the original Samurai 1.3 sources with `ASHELL_POSIX_PROFILE=spawn make` and `ifne` from moreutils 0.70 with `ASHELL_POSIX_PROFILE=fork clang ifne.c -o ifne.wasm` from its source directory.

I used `pack-wasm` in Full and installed both commands through `pkg` in Mini. The installed Wasm files matched the compiler outputs byte for byte. Samurai ran the job above, reported a failing child and recovered on the next run. The Wasm version of `cat` received all 159,754 bytes from `ifne` in both apps.
