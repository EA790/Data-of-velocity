#!/usr/bin/env bash
# Regenerate every Blender-authored asset in assets/models from the scripts in
# tools/asset-pipeline/blender/. Run after editing a script, then re-import in Godot:
#
#   tools/asset-pipeline/build-assets.sh            # model + .blend + report
#   tools/asset-pipeline/build-assets.sh --previews # also render the 3 Cycles CPU previews
#   tools/godot --headless --path . --import
#
# No GUI is needed: Blender runs with --background --factory-startup.
# Set BLENDER=/path/to/blender to override the pinned tools/blender wrapper.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

BLENDER="${BLENDER:-$ROOT/tools/blender}"
PREVIEW_ARGS=(--no-preview)
for arg in "$@"; do
  case "$arg" in
    --previews) PREVIEW_ARGS=() ;;
    *) echo "build-assets: unknown option $arg (supported: --previews)" >&2; exit 2 ;;
  esac
done

mkdir -p assets/models/cars assets/blender/previews

"$BLENDER" --background --factory-startup --python-exit-code 1 \
  --python tools/asset-pipeline/blender/build_bram_r3_gt.py -- \
  --glb assets/models/cars/bram_r3_gt.glb \
  --blend assets/blender/bram_r3_gt.blend \
  --previews assets/blender/previews \
  --report assets/blender/bram_r3_gt_report.json \
  "${PREVIEW_ARGS[@]}"

# Blender keeps a backup of the previous .blend next to it; never ship it.
rm -f assets/blender/bram_r3_gt.blend1
echo "build-assets: done (assets/models/cars/bram_r3_gt.glb)"
