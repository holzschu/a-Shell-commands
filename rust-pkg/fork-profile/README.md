# Indexed fork profile

`ashell-fork-profile ASYNCIFIED_INPUT NEW_OUTPUT` indexes the memory, globals, tables and functions needed by the a-Shell snapshot ABI. By default it rejects exception handling. `--numeric-eh` admits numeric tags but rejects every exception-reference catch and throw. `--standard-eh` also admits the immediate rethrow described below. The producer never overwrites the input or any existing output.

## C `setjmp` / `longjmp`

For WASI SDK 34 and Binaryen 133, compile the guest with `-mllvm -wasm-enable-sjlj -lsetjmp`. Asyncify the legacy EH input, then convert its EH operators to the standardized form in the same pass sequence. Feeding `try_table` directly to Asyncify on this Binaryen release aborts in `Flatten`.

```sh
wasm-opt raw.wasm --all-features --disable-compact-imports --asyncify \
  --pass-arg=asyncify-imports@ashell_v1.process_fork --translate-to-exnref \
  -o standard.async.wasm
ashell-fork-profile --standard-eh standard.async.wasm indexed.wasm
wasm-tools validate indexed.wasm
```

`--standard-eh` only admits standard EH. Local exception tags are recreated from the same image when a fresh instance is made; they are not serialized in its store snapshot. Imported/exported tags and reference-valued tag payloads remain excluded. The one supported exception-reference flow is `catch_all_ref` branching to an `(result exnref)` block whose very next instruction after `end` is `throw_ref`. It cannot call the host or suspend with the caught reference live. Typed reference catches, delayed rethrows and unpaired `throw_ref` remain excluded. The preexisting store-shape restrictions are unchanged. Selecting the profile does not install an engine or imply that every a-Shell release supports these instructions. Disable compact imports explicitly: Binaryen 133 can emit them for an ordinary module with many imports when `--all-features` is set, but the indexed profile uses the standard import encoding.

Run `bash check-sjlj.sh PRODUCER ASHELL WASI_SDK WABT` with absolute paths, where `ASHELL` is an upstream a-Shell checkout containing the commit in `../process-overlay-version`. The test uses WABT 1.0.42 and compiles the same two branches in a hosted `wasm2c` instance. It requires the fresh instance to rewind once without replaying the initial fork and exit 37 via `longjmp`; the original instance must rewind once and exit 38. It also runs CLI rejection cases. The synthetic fork results distinguish the branches but do not qualify an ExtensionKit worker, inherited FD, or iPhone run.
