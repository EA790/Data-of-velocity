#!/usr/bin/env bash
# Builds Velocity's Android APK using only what lives in android/.
#
#   android/build-apk.sh            # auto: release when a keystore is provided, else debug
#   android/build-apk.sh --debug    # debug-signed APK (testing only)
#   android/build-apk.sh --release  # release-signed APK (needs a keystore)
#
# Godot binary: $GODOT_BIN if set, else the project's tools/godot wrapper (pinned
# 4.8-stable, fetched into ~/.cache/freecode-tools on first use).
# Output: android/build/velocity.apk (arm64-v8a, package com.shutberry.velocity).
#
# Release signing (same variables the GitHub workflow passes in):
#   ANDROID_KEYSTORE_BASE64     base64 of the release keystore (or use ANDROID_KEYSTORE_PATH)
#   ANDROID_KEYSTORE_PASSWORD   keystore password
#   ANDROID_KEY_ALIAS           key alias inside the keystore (default: velocity)
#
# Android SDK: set ANDROID_HOME / ANDROID_SDK_ROOT (the workflow does this) with
# build-tools 34.0.0 and platform 34 installed.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(dirname "$here")"
out="$here/build/velocity.apk"
preset="$here/export_presets.cfg"

mode="auto"
for arg in "$@"; do
  case "$arg" in
    --release) mode="release" ;;
    --debug) mode="debug" ;;
    -h|--help) sed -n '2,15p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "android/build-apk.sh: unknown argument '$arg' (use --debug or --release)" >&2; exit 2 ;;
  esac
done

[ -f "$root/project.godot" ] || { echo "android/build-apk.sh: $root is not a Godot project" >&2; exit 1; }
[ -f "$preset" ] || { echo "android/build-apk.sh: missing $preset" >&2; exit 1; }

# Godot only resolves export presets at the project root, so restore the Android preset from
# this folder when the root copy is absent or has no Android preset (fresh checkout, mirror).
if ! grep -q 'platform="Android"' "$root/export_presets.cfg" 2>/dev/null; then
  echo "android/build-apk.sh: restoring export_presets.cfg from android/export_presets.cfg"
  cp "$preset" "$root/export_presets.cfg"
fi

godot="${GODOT_BIN:-}"
if [ -z "$godot" ]; then
  if [ -x "$root/tools/godot" ]; then
    godot="$root/tools/godot"
  else
    godot="$(command -v godot || true)"
  fi
fi
[ -n "$godot" ] || { echo "android/build-apk.sh: no Godot binary found (set GODOT_BIN)" >&2; exit 1; }

keystore="${ANDROID_KEYSTORE_PATH:-}"
if [ -z "$keystore" ] && [ -n "${ANDROID_KEYSTORE_BASE64:-}" ]; then
  keystore="${TMPDIR:-/tmp}/velocity-release.keystore"
  printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 -d > "$keystore"
  chmod 600 "$keystore"
  cleanup_keystore=1
fi
cleanup() { if [ "${cleanup_keystore:-0}" = "1" ] && [ -n "${keystore:-}" ]; then rm -f "$keystore"; fi; }
trap cleanup EXIT

if [ "$mode" = "auto" ]; then
  if [ -n "$keystore" ]; then mode="release"; else mode="debug"; fi
fi

mkdir -p "$here/build"
echo "android/build-apk.sh: godot=$godot mode=$mode out=$out"
"$godot" --version 2>/dev/null | tail -1 || true

export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
echo "android/build-apk.sh: importing project resources"
"$godot" --headless --path "$root" --import

if [ "$mode" = "release" ]; then
  [ -n "$keystore" ] || { echo "android/build-apk.sh: --release needs ANDROID_KEYSTORE_PATH or ANDROID_KEYSTORE_BASE64" >&2; exit 1; }
  export GODOT_ANDROID_KEYSTORE_RELEASE_PATH="$keystore"
  export GODOT_ANDROID_KEYSTORE_RELEASE_USER="${ANDROID_KEY_ALIAS:-velocity}"
  export GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD="${ANDROID_KEYSTORE_PASSWORD:-}"
  echo "android/build-apk.sh: exporting RELEASE-SIGNED APK"
  "$godot" --headless --path "$root" --export-release "Android" "$out"
else
  echo "android/build-apk.sh: exporting DEBUG-SIGNED APK (testing only)"
  "$godot" --headless --path "$root" --export-debug "Android" "$out"
fi

test -s "$out"
echo "android/build-apk.sh: built $out"
ls -l "$out"
if command -v sha256sum >/dev/null; then sha256sum "$out"; fi

apksigner="$(ls "${ANDROID_HOME:-/nonexistent}"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1 || true)"
if [ -n "$apksigner" ]; then
  echo "android/build-apk.sh: verifying signature with $apksigner"
  "$apksigner" verify --print-certs "$out"
fi
