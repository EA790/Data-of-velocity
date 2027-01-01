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

# --- External cars (Polyy.AI "25 Realistic Cars" + LibreCorsa LC-GT3) -------------------------
# Raw downloads live outside the repo in ~/.cache/velocity-raw-cars (never in assets/blender/raw_cars).
# fetch_external_packs.sh re-downloads them when the cache is missing; pass --skip-external to
# rebuild only the procedural hero car.
CACHE="${VELOCITY_RAW_CARS:-$HOME/.cache/velocity-raw-cars}"
if [ "${1:-}" != "--skip-external" ]; then
  if [ ! -f "$CACHE/lc_gt3/lc-gt3.glb" ] || [ ! -f "$CACHE/polyy/Azure Rally.glb" ] || [ ! -f "$CACHE/polyy/Amber V12.glb" ]; then
    echo "build-assets: raw packs missing from $CACHE — fetching"
    tools/asset-pipeline/fetch_external_packs.sh
  fi
  NORMALIZE=(tools/asset-pipeline/blender/import_and_normalize_cars.py)
  "$BLENDER" --background --factory-startup --python-exit-code 1 --python "${NORMALIZE[@]}" -- \
    --src "$CACHE/lc_gt3/lc-gt3.glb" --car-id stratos_gallardo_lpv \
    --glb assets/models/cars/stratos_gallardo_lpv.glb --blend assets/blender/stratos_gallardo_lpv.blend \
    --report assets/blender/stratos_gallardo_lpv_report.json --lod0-max-tris 90000 \
    --previews assets/blender/previews/stratos_gallardo_lpv "${PREVIEW_ARGS[@]}"
  "$BLENDER" --background --factory-startup --python-exit-code 1 --python "${NORMALIZE[@]}" -- \
    --src "$CACHE/polyy/Azure Rally.glb" --car-id valkyr_rs9 \
    --glb assets/models/cars/valkyr_rs9.glb --blend assets/blender/valkyr_rs9.blend \
    --report assets/blender/valkyr_rs9_report.json --lod0-max-tris 48000 \
    --previews assets/blender/previews/valkyr_rs9 "${PREVIEW_ARGS[@]}"
  "$BLENDER" --background --factory-startup --python-exit-code 1 --python "${NORMALIZE[@]}" -- \
    --src "$CACHE/polyy/Amber V12.glb" --car-id solstice_f40r \
    --glb assets/models/cars/solstice_f40r.glb --blend assets/blender/solstice_f40r.blend \
    --report assets/blender/solstice_f40r_report.json --lod0-max-tris 48000 \
    --previews assets/blender/previews/solstice_f40r "${PREVIEW_ARGS[@]}"
fi

# Blender keeps a backup of the previous .blend next to it; never ship those.
rm -f assets/blender/*.blend1
echo "build-assets: done"
