# GNU process package smoke test

`gnu-env.sh` requires a disposable a-Shell Mini library and a WebView runtime with `ashell_v1` spawn, wait and same-descriptor `dup2`. Pass the package catalogue URL and asset mirror URL as arguments. The mirror must serve the `gnu-env.wasm` release asset named in the installer. A local mirror inside the app's Documents directory can use `file://` URLs. Run from an empty scratch directory with no prior `gnu-env` installation:

```sh
dash gnu-env.sh "$catalog_url" "$asset_url"
```

The script checks the installed guest's SHA-256, launcher contents, child environment, exit 7, stdout, and removal of the launcher, guest and uninstall receipt. Run against a catalogue without `gnu-env` for the negative install case; `pkg` may return success even when the package is absent, so the test uses the installed files as evidence. Package removal uses stock `pkg`, which also attempts to update the manual database.
