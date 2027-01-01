# Android APK export (Godot 4.8, signed, `arm64-v8a`)

The project is ready to export, but a signed APK can only be built on a machine that has
the three tools below installed. The cloud workspace this project was prepared in has
**none of them**, so no APK was produced there.

| Tool | Needed for | Check | Cloud workspace status |
|---|---|---|---|
| Godot **4.8-stable** export templates (Android) | non-gradle APK export | `ls ~/.local/share/godot/export_templates/4.8.stable/` shows `android_debug.apk`, `android_release.apk` | **missing** (directory does not exist) |
| **JDK 17** (`java`, `javac`, `keytool`) | signing (`keytool`, `apksigner`) and template setup | `java -version` | **missing** (`java`/`javac`/`keytool` not on PATH) |
| **Android SDK** (`cmdline-tools`, `platform-tools`, `platforms;android-34`, `build-tools;34.0.0`) | `apksigner`, `zipalign`, ADB | `echo $ANDROID_HOME` and `ls "$ANDROID_HOME"` | **missing** (`ANDROID_HOME` / `ANDROID_SDK_ROOT` unset, no SDK directory) |

Renderer / import settings already verified in `project.godot`:

- `rendering/renderer/rendering_method="mobile"` (Mobile renderer, Vulkan)
- `textures/vram_compression/import_etc2_astc=true` (ETC2/ASTC import for Android)
- `display/window/handheld/orientation=4` (sensor landscape)

## 1. Install the missing tools

```sh
# a) Godot 4.8-stable export templates (~/.local/share/godot/export_templates/4.8.stable/)
#    Download "Godot_v4.8-stable_export_templates.tpz" from the Godot 4.8 release page and
#    unzip it so that android_debug.apk / android_release.apk sit in 4.8.stable/.
mkdir -p ~/.local/share/godot/export_templates/4.8.stable
unzip -j -o Godot_v4.8-stable_export_templates.tpz 'templates/android_*' -d ~/.local/share/godot/export_templates/4.8.stable
# also copy the Linux/Windows/macOS templates from the same .tpz if you export elsewhere.

# b) JDK 17 (Debian/Ubuntu)
sudo apt-get install -y openjdk-17-jdk

# c) Android SDK command line tools + packages
export ANDROID_HOME="$HOME/Android/Sdk"
mkdir -p "$ANDROID_HOME/cmdline-tools"
# unzip commandlinetools-linux-*.zip so that "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" exists
sdkmanager --licenses
sdkmanager "platform-tools" "platforms;android-34" "build-tools;34.0.0"
```

In the Godot editor, point **Editor Settings → Export → Android** at the JDK 17 folder and
the Android SDK path (or export `ANDROID_HOME`, `JAVA_HOME` in the shell).

## 2. Create the release keystore (never commit it)

```sh
mkdir -p ~/velocity-keys
keytool -genkeypair -v \
  -keystore ~/velocity-keys/velocity-release.keystore \
  -alias velocity \
  -keyalg RSA -keysize 2048 -validity 10000
chmod 600 ~/velocity-keys/velocity-release.keystore
```

Keep the keystore and its passwords outside the project folder (or at least outside Git —
`*.keystore`, `*.jks` and `keystore.properties` are in `.gitignore`). Back it up safely: an
app update must be signed with the same key.

## 3. Export preset

`export_presets.cfg` (committed) defines the `Android` preset:

- package id `com.seahillcities.velocity`, app name `Velocity`, version `0.1.0` (code 1)
- `arm64-v8a` only (no 32-bit x86 / armeabi-v7a), APK format (`gradle_build/export_format=0`)
- no Gradle build required (`gradle_build/use_gradle_build=false`)
- `package/signed=true`
- keystore fields are intentionally **empty** in the committed file

The release key is passed through Godot's environment variables instead of editing the
committed file:

```sh
export GODOT_ANDROID_KEYSTORE_RELEASE_PATH="$HOME/velocity-keys/velocity-release.keystore"
export GODOT_ANDROID_KEYSTORE_RELEASE_USER="velocity"
export GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD="<keystore password>"
```

(Equivalently, set the keystore path/user/password in the editor's Android export preset
dialog locally — do not commit those values.)

## 4. Export

```sh
mkdir -p build
tools/godot --headless --path . --import
tools/godot --headless --path . --export-release "Android" build/velocity.apk
```

Use `--export-debug "Android" build/velocity-debug.apk` for a debug build (signed with the
debug keystore from `export/android/debug_keystore`, auto-created by the editor when
`keytool` is available).

The APK is written to `build/velocity.apk` (`build/` is gitignored). To install on a
device: `adb install -r build/velocity.apk`. The device must support Vulkan (the Mobile
renderer requires it; ETC2/ASTC textures are imported for Android).

## What was verified without the toolchain

`tools/godot --headless --path . --import` and `tools/godot --headless --path . -- --smoke`
both pass in the cloud workspace, so scripts, resources, the world streaming and the UI
are export-ready; only the template/JDK/SDK side of the APK build is unverified here.
