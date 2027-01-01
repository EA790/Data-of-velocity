#!/usr/bin/env bash
# Regenerate every Blender-authored asset in assets/models from the scripts in
# tools/asset-pipeline/blender/. Run after editing a script, then re-import in Godot:
#
#   tools/asset-pipeline/build-assets.sh
#   tools/godot --headless --path . --import
#
# No GUI is needed: Blender runs with --background --factory-startup.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

mkdir -p assets/models assets/blender

"$ROOT/tools/blender" --background --factory-startup --python-exit-code 1 \
  --python tools/asset-pipeline/blender/export_crystal.py -- \
  --out assets/models/crystal.glb --blend assets/blender/crystal.blend

echo "build-assets: done"
