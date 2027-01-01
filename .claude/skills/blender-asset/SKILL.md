---
name: blender-asset
description: "Authors a 3D asset in Blender headless (bpy script) and exports it to Godot as .glb. Use when a new model, prop or kit piece is needed, or an existing Blender-authored asset must change."
argument-hint: "[asset-name] | rebuild | list"
user-invocable: true
allowed-tools: Read, Glob, Grep, Write, Edit, AskUserQuestion, Bash(tools/blender *), Bash(tools/asset-pipeline/build-assets.sh*), Bash(tools/godot --headless --path . --import*), Bash(tools/godot --headless --path . --quit-after *), Bash(ls *)
model: sonnet
---

# Blender Asset

Turns an asset need into three artefacts: a deterministic bpy script, a `.blend` source, and a `.glb` that
Godot 4.8 imports as a `PackedScene`. Fits the rigour `minimal` floor as well as studio mode: there is no
design document prerequisite, the asset itself is the deliverable.

**Freecode adaptation:** the studio was written for Claude Code. Tool names below are studio vocabulary —
use `question` for AskUserQuestion, `shell` for Bash, `subagent` (agent: general) for Agent. The full
translation is in `AGENTS.md` at the repo root.

Verdicts this skill emits: **COMPLETE** (asset built and imported), **FAILED** (build or import errored),
**NOT ASSESSED** (no display: the visual result was not seen — always reported alongside COMPLETE).

## 1. Parse Arguments

- **`<asset-name>`** — build that asset (create the script if missing).
- **`rebuild`** — run `tools/asset-pipeline/build-assets.sh` then re-import; report each `EXPORT_OK`.
- **`list`** — list `tools/asset-pipeline/blender/export_*.py`, the `.glb` files in `assets/models/`, and
  the scripts registered in `build-assets.sh`. Report mismatches.
- **No arguments** — ask with the question tool what the asset is for: `A prop for a level`,
  `The player or an enemy`, `A piece of UI or HUD`, `Something else`.

## 2. Read the Project

1. `docs/blender-pipeline.md` — the contract (paths, conventions, what is verifiable).
2. `docs/engine-reference/blender/VERSION.md` — pinned Blender version and 5.x API notes.
3. `tools/asset-pipeline/blender/export_crystal.py` — the reference script to copy the shape of.
4. `tools/asset-pipeline/build-assets.sh` — where scripts are registered.
5. The brief (`design/game-brief.md`) or design doc that asks for this asset, if one exists.

If the asset name already has a script, this is a **change**, not a new asset: read it first and propose
the change on top of it.

## 3. Pin the Spec

Decide, and confirm with the user where the answer is not given by the design:

| Field | Default when unspecified |
|-------|--------------------------|
| Asset name (snake_case) | from the argument |
| Output | `assets/models/<name>.glb`, source `assets/blender/<name>.blend` |
| Size (metres, base at y = 0) | prop: ~0.5 m tall; character: ~1.8 m |
| Triangle budget | ≤ 200 tris for a small prop, ≤ 2,000 for a hero asset |
| Material | one Principled BSDF; state base colour + whether it glows |
| Collision | none unless the player collides with it (then `<name>-colonly.glb`) |

## 4. Draft the Script

Show the script plan (topology, bmesh ops, material, export call) before writing. Then ask:
"May I write this to `tools/asset-pipeline/blender/export_<name>.py` and register it in
`tools/asset-pipeline/build-assets.sh`?"

The script **must** follow `docs/blender-pipeline.md` § Conventions: deterministic seed, base-origin,
triangulated, `export_yup=True`, `.blend` under `assets/blender/`, print one `EXPORT_OK ...` line or raise.

## 5. Build

Run `bash tools/asset-pipeline/build-assets.sh` (in Freecode: `shell`). Read the `EXPORT_OK` line.

- No `EXPORT_OK` line, a non-zero exit, or `EXPORT_FAILED:` in stderr → **FAILED**. Quote the output, fix the
  script, rerun. Do not report a build that did not emit its verdict.
- `EXPORT_OK ... tris=N bytes=N` → continue.

## 6. Import into Godot and Use It

1. Run `tools/godot --headless --path . --import`. It must exit 0, and
   `ls .godot/imported | grep <name>.glb` must list a `.scn` file. An error, or no `.scn` → **FAILED**;
   the usual cause is a file inside Godot's tree that Godot tries to import (a `.blend` outside
   `assets/blender/`), or a malformed `.glb`.
2. Show how the asset is referenced in GDScript:
   `const SCENE: PackedScene = preload("res://assets/models/<name>.glb")`, then `SCENE.instantiate()`.
   If the scene should place it, ask before editing the scene or script that uses it.
3. Run `tools/godot --headless --path . --quit-after 120` and confirm the run still prints the scene's
   ready line with no script errors.

## 7. Report

Show: asset name, paths written, `EXPORT_OK` line (tris, bytes), import result, where it is used, and the
line:

> Visual result: **NOT ASSESSED** — this environment has no display, so the rendered look was not seen.
> Open the project in the Godot editor on a machine with a display to check it.

Verdict: **COMPLETE** when the build and import verdicts both passed; otherwise **FAILED** with the step
that failed. Do not commit unless the user asks.
