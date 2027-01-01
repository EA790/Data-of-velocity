#!/usr/bin/env bash
# Fetch the approved external car packs into a cache OUTSIDE the project and extract
# only the source models the normalizer needs.
#
#   tools/asset-pipeline/fetch_external_packs.sh            # everything
#   tools/asset-pipeline/fetch_external_packs.sh lc-gt3     # only LibreCorsa LC-GT3
#   tools/asset-pipeline/fetch_external_packs.sh polyy      # only Polyy.AI "25 Realistic Cars"
#
# Cache: $VELOCITY_RAW_CARS_CACHE (default ~/.cache/velocity-raw-cars)
#   lc_gt3/lc-gt3.glb                     LC-GT3 by LibreCorsa (AGPL-3.0-or-later + additional terms)
#   polyy/<Car Name>.glb                  selected Polyy.AI cars (see POLYY_CARS below)
#
# The raw packs are large (LC-GT3 ~20 MB, Polyy ~370 MB) and are not stored in the
# project or in git; this script is the reproducible entry point that re-creates them.
# itch.io free downloads go through a CSRF handshake: game page -> download_url ->
# download page -> /file/<upload_id> -> signed R2 URL (valid 60 s) -> curl -L.
set -euo pipefail

CACHE="${VELOCITY_RAW_CARS_CACHE:-$HOME/.cache/velocity-raw-cars}"
UA="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/126 Safari/537.36"

# Polyy.AI cars we ship (each becomes a Velocity car in data/cars/):
#   Azure Rally.glb  -> valkyr_rs9        (AWD rally sedan)
#   Amber V12.glb    -> solstice_f40r     (Super RWD)
#   Garnet GT.glb    -> valenza_911_gt3x  (Sports RWD; CC0 1.0)
POLYY_CARS=(
  "Azure Rally.glb"
  "Amber V12.glb"
  "Garnet GT.glb"
)

csrf_from() { grep -oE 'csrf_token" value="[^"]+' "$1" | head -1 | sed 's/.*value="//'; }

# itch_download <game_url> <upload_id> <dest_zip>
itch_download() {
  local game_url="$1" upload_id="$2" dest="$3" jar page dl_url page_csrf file_url
  jar="$(mktemp)"; page="$(mktemp)"; dl_url="$(mktemp)"
  curl -sL --max-time 30 -A "$UA" -c "$jar" "$game_url" -o "$page"
  local game_csrf; game_csrf="$(csrf_from "$page")"
  local dl; dl="$(curl -s --max-time 30 -A "$UA" -b "$jar" -c "$jar" -X POST \
      --data-urlencode "csrf_token=$game_csrf" "$game_url/download_url" \
      | python3 -c 'import sys,json;print(json.load(sys.stdin)["url"])')"
  curl -sL --max-time 30 -A "$UA" -b "$jar" -c "$jar" "$dl" -o "$dl_url"
  page_csrf="$(csrf_from "$dl_url")"
  file_url="$(curl -s --max-time 30 -A "$UA" -b "$jar" -c "$jar" -H "Referer: $dl" -X POST \
      --data-urlencode "csrf_token=$page_csrf" --data "source=game_download" \
      "$game_url/file/$upload_id" | python3 -c 'import sys,json;print(json.load(sys.stdin)["url"])')"
  curl -sL --max-time 600 -A "$UA" -o "$dest" -w "downloaded $(basename "$dest"): http=%{http_code} bytes=%{size_download}\n" "$file_url"
  rm -f "$jar" "$page" "$dl_url"
}

fetch_lc_gt3() {
  local dir="$CACHE/lc_gt3" zip="$CACHE/lc-gt3-car.zip"
  mkdir -p "$dir"
  if [ ! -f "$zip" ]; then
    itch_download "https://librecorsa.itch.io/lc-gt3" "22178367" "$zip"
  fi
  unzip -q -o "$zip" lc-gt3.glb LICENSE ADDITIONAL-TERMS.md README.txt -d "$dir"
  ls -la "$dir/lc-gt3.glb"
}

fetch_polyy() {
  local dir="$CACHE/polyy" zip="$CACHE/polyy-25-realistic-cars.zip"
  mkdir -p "$dir"
  if [ ! -f "$zip" ]; then
    itch_download "https://polyyai.itch.io/25-realistic-cars" "22162503" "$zip"
  fi
  python3 - "$zip" "$dir" "${POLYY_CARS[@]}" <<'PY'
import sys, zipfile, os
zip_path, out_dir = sys.argv[1], sys.argv[2]
wanted = set(sys.argv[3:])
with zipfile.ZipFile(zip_path) as z:
    for info in z.infolist():
        base = os.path.basename(info.filename)
        if base in wanted or base in ("README.txt", "LICENSE.txt"):
            with z.open(info) as src, open(os.path.join(out_dir, base), "wb") as dst:
                dst.write(src.read())
            print("extracted", base, info.file_size)
PY
  ls -la "$dir"
}

case "${1:-all}" in
  lc-gt3) fetch_lc_gt3 ;;
  polyy) fetch_polyy ;;
  all) fetch_lc_gt3; fetch_polyy ;;
  *) echo "usage: $0 [all|lc-gt3|polyy]" >&2; exit 2 ;;
esac
