# android/ — Velocity APK build

Everything needed to build the Android APK lives in this folder. It works on a GitHub runner
and on a Linux machine with the Android SDK installed.

| File | Purpose |
|---|---|
| `build.yml` | GitHub Actions workflow: Build Android APK. **Must be moved to `.github/workflows/build.yml` to run** (GitHub only runs workflows from that path). |
| `build-apk.sh` | The whole build: resolves Godot 4.8-stable, imports, exports (release if a keystore is present, else debug), verifies the signature. |
| `export_presets.cfg` | The Android export preset — arm64-v8a, `com.shutberry.velocity`, output `android/apk/velocity.apk`. Restored to the project root automatically if the root copy has no Android preset. |
| `apk/` | Where the built APK lands (`android/apk/velocity.apk`). |

## Run it locally

```bash
export ANDROID_HOME="$HOME/Android/Sdk"      # build-tools 34.0.0 + platform 34
bash android/build-apk.sh --debug            # → android/apk/velocity.apk
```

Release signing, with your own keystore (never commit it):

```bash
export ANDROID_KEYSTORE_BASE64="$(base64 -w0 ~/keys/release.keystore)"
export ANDROID_KEYSTORE_PASSWORD='…'
export ANDROID_KEY_ALIAS=velocity
bash android/build-apk.sh --release
```

`GODOT_BIN=/path/to/godot` overrides the engine binary; by default the repo's `tools/godot`
wrapper fetches the pinned 4.8-stable build into `~/.cache/freecode-tools`.

## Run it on GitHub

1. Move `android/build.yml` → `.github/workflows/build.yml` (pencil → edit the path → commit).
2. Optionally add release signing secrets under **Settings → Secrets and variables → Actions**:
   `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`,
   `ANDROID_KEY_PASSWORD`. With no secrets the workflow generates a debug keystore and
   debug-signs the APK, so manual builds work out of the box.
3. Run it from **Actions → Build Android APK → Run workflow** (choose `signing`: `auto`,
   `debug` or `release`), or push a `v*` tag (`git tag v0.1.0 && git push origin v0.1.0`).

The runner sets up Temurin 17 and the Android SDK (`cmdline-tools`, `platform-tools`,
`platforms;android-34`, `build-tools;34.0.0`), caches the Godot 4.8-stable Linux binary and its
`4.8.stable` export templates with `actions/cache@v4`, then calls `bash android/build-apk.sh`
(headless `--export-debug` / `--export-release` with the `Android` preset).

Output: **velocity-apk** artifact (`android/apk/velocity.apk`, 14 days). On a `v*` tag the same
APK is attached to the GitHub Release (`softprops/action-gh-release@v2`). Nothing is committed
back to the repository.

## Notes

- Godot 4.8-stable exports APKs directly, no Gradle custom build required
  (`gradle_build/use_gradle_build=false`); `package/signed=true` in the preset makes the
  export sign with the debug or release keystore.
- The output stays inside this folder (`android/apk/`), so the project root stays clean and
  `build/` from older setups is not reused.
- Godot only reads presets from the project root, which is why `build-apk.sh` restores the
  root `export_presets.cfg` when it is missing the Android block.
