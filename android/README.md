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
2. Add the signing secrets under **Settings → Secrets and variables → Actions**:
   `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`,
   `ANDROID_KEY_PASSWORD`. Without them the workflow still builds a debug-signed APK.
3. Every push touching `android/`, `src/`, `data/`, `assets/`, `project.godot` or
   `export_presets.cfg` rebuilds it; it also runs after a **Sync game source** mirror, on
   `v*` tags (APK attached to the Release), and by hand from the Actions tab.

Artifact: **velocity-apk** (`android/apk/velocity.apk`, 30 days).

## Notes

- Godot 4.8-stable exports APKs directly, no Gradle custom build required
  (`gradle_build/use_gradle_build=false`); `package/signed=true` in the preset makes the
  export sign with the debug or release keystore.
- The output stays inside this folder (`android/apk/`), so the project root stays clean and
  `build/` from older setups is not reused.
- Godot only reads presets from the project root, which is why `build-apk.sh` restores the
  root `export_presets.cfg` when it is missing the Android block.
