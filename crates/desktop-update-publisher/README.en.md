# desktop-update-publisher

`desktop-update-publisher` is the release-side CLI for `desktop-updater`. Given an already-built portable ZIP, it computes SHA-256 and exact size, writes `updates/stable.json`, and creates the detached Base64 Ed25519 signature `updates/stable.json.sig`.

`create --expected-public-key <Base64>` verifies the public key derived from the private key before it writes either update file. The shared GitHub Action requires this check.

```powershell
# Run only in a controlled terminal. The private key belongs only in a GitHub Environment secret.
cargo run -p desktop-update-publisher -- keygen
```

See the [portable-update guide](../../docs/portable-update-guide.md) for arguments, GitHub Action use, and key-management requirements.

## Universal macOS apps

`create --target macos-universal` uses the same schema 1 manifest and Ed25519 signature. The ZIP must contain a single `.app` root with every file declared in `desktop-update.toml`. The whole application bundle is replaced, so `preserve_files` must be empty. For example:

```toml
app_id = "com.example.myapp"
channel = "stable"
archive_root = "MyApp.app"
replace_files = [
  "Contents/Info.plist",
  "Contents/MacOS/MyApp",
  "Contents/MacOS/MyAppUpdater",
  "Contents/_CodeSignature/CodeResources",
]
```

Include any additional files from the actual bundle in `replace_files`. Entries must use normalized ASCII paths. Duplicate or case-conflicting paths, symbolic links, special files, and content outside the bundle are rejected. The publisher checks archive layout and extraction size. The calling workflow builds and verifies the universal architecture and app signature.

The shared Action supports macOS runners. Install stable Rust and upload the ZIP before calling it with the existing inputs and `target: macos-universal`. It commits the signed manifest to the product repository's default branch.
