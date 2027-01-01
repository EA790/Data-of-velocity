# android/apk/ — build output

`build-apk.sh` writes the APK it produces to this folder:

```
android/apk/velocity.apk
```

Nothing else belongs here. Two ways to get a file in it:

- **Locally:** `bash android/build-apk.sh --debug` (or `--release` with a keystore) — the APK
  appears here, then `git add android/apk/velocity.apk` if you want it in the repository.
- **CI:** the *Build Android APK* workflow uploads the same file as the `velocity-apk` artifact
  and, on a `v*` tag, attaches it to the GitHub Release.

Note: a built APK is ~30–50 MB. Committing one per build grows the repository history
permanently (Git stores every version), so prefer the Release asset or the artifact for
published builds and only commit here when you deliberately want to pin one version.
