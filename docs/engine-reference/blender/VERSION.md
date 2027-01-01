# Blender — Version Reference

| Field | Value |
|-------|-------|
| **Engine Version** | Blender 5.3.1 LTS |
| **Installed at pin time** | 5.3.1, build date 2026-12-08 — probed via `tools/blender --version`, 2027-01-01 |
| **Release Date** | Blender 5.3 series, December 2026 (5.3.0 / 5.3.1) |
| **Project Pinned** | 2027-01-01 |
| **Last Docs Verified** | 2027-01-01 (build script run headless against 5.3.1; glTF exporter + Principled BSDF inputs exercised) |
| **LLM Knowledge Cutoff** | May 2025 (Blender 4.2 knowledge is reliable; 4.3–5.x changes are not) |

## How Blender is used here

Blender is **not** the game engine — it is the offline asset authoring tool for Godot 4.8.

- Binary: `tools/blender` (pinned 5.3.1, cached in `~/.cache/freecode-tools/blender-5.3.1`).
- Execution: always headless — `--background --factory-startup --python-exit-code 1 --python <script>`.
  There is no display in this environment, so GUI-only operators and viewport work cannot be verified here.
- Output contract: script → `assets/blender/<name>.blend` (source, ignored by Godot via `.gdignore`)
  and `assets/models/<name>.glb` (glTF binary, Y-up, imported by Godot as a `PackedScene`).
- One script per asset under `tools/asset-pipeline/blender/export_<name>.py`; `tools/asset-pipeline/build-assets.sh`
  runs them all and must print `EXPORT_OK` for each.
- Deterministic: seed every random choice so a rebuild never churns the committed `.glb`.

## 5.x notes that bite scripts written for 4.x

| Area | 4.x habit | 5.3 behaviour |
|------|-----------|---------------|
| Material nodes | `mat.use_nodes = True` unconditionally | Materials always use nodes; flipping `use_nodes` emits a `DeprecationWarning` ("expected to be removed in Blender 6.0"). Only set it when `mat.node_tree is None` |
| Emission socket | `bsdf.inputs["Emission"]` | `bsdf.inputs["Emission Color"]` (4.x renamed it; 5.x keeps the new name) |
| glTF export | `export_scene.gltf(export_format="GLB", export_apply=True, export_yup=True)` | Unchanged in 5.3.1 — verified with this project's crystal script |
| Background log noise | — | `system.path | WARNING Could not get a list of mounted file-systems` is container noise, not an error |

Anything not verified against the installed 5.3.1 is marked `NOT SOURCEABLE` — do not fill it from training data.
