#!/usr/bin/env bash
# Re-fetch the pinned Godot 4.8 and Blender 5.3.1 binaries into
# ~/.cache/freecode-tools (outside the project — the cache is NOT backed up and
# is wiped whenever the workspace is recycled).
#
#   tools/bootstrap-tools.sh
#
# Nothing is lost when the cache disappears: `tools/godot` and `tools/blender`
# each fetch their own binary on first use anyway. Run this once after a fresh
# workspace to avoid the wait on the first build (Blender is ~500 MB download
# and extracts for about a minute).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo "bootstrap-tools: Godot ..."
tools/godot --headless --version | tail -1

echo "bootstrap-tools: Blender ..."
tools/blender --version | head -1

echo "bootstrap-tools: ready"
