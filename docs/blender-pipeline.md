# Blender → Godot Asset Pipeline

The studio's art path: **Blender 5.3.1 headless (bpy) authors the mesh → glTF binary → Godot 4.8 imports it.**
Everything runs from the shell with no GUI and no display.

```
tools/asset-pipeline/blender/export_<name>.py     one script per asset (build mesh + material + export)
        │  tools/asset-pipeline/build-assets.sh
        ├─► assets/blender/<name>.blend             source file, for humans opening Blender later
        └─► assets/models/<name>.glb                glTF binary the game uses
                 │  tools/godot --headless --path . --import
                 └─► res://assets/models/<name>.glb   a PackedScene in Godot
```

## Commands

```bash
# rebuild every authored asset (prints EXPORT_OK per asset; non-zero exit on failure)
tools/asset-pipeline/build-assets.sh

# re-import after new or changed .glb files
tools/godot --headless --path . --import

# headless smoke run of the game (120 frames)
tools/godot --headless --path . --quit-after 120

# run one script by hand
tools/blender --background --factory-startup --python-exit-code 1 \
  --python tools/asset-pipeline/blender/export_crystal.py -- --out assets/models/crystal.glb --blend assets/blender/crystal.blend
```

## Conventions an asset script must follow

| Rule | Why |
|------|-----|
| Deterministic output (fixed seed, no ungated `random`, no timestamps) | A rebuild must not churn the committed `.glb` |
| Origin at the base of the asset (sits on `y = 0` in Godot) | Placement in Godot is just `position` |
| Export with `export_yup=True` (glTF default) | Godot is Y-up; the exporter converts from Blender Z-up |
| Triangulate faces, flat-shade where the look wants facets | No surprises in collision or normals |
| Principled BSDF only; set emission via `Emission Color` / `Emission Strength` | 5.x socket names; also maps to Godot's `StandardMaterial3D` |
| Save the `.blend` **under `assets/blender/` which holds a `.gdignore`** | A `.blend` inside Godot's resource tree makes `godot --import` silently import nothing (hit and fixed 2027-01-01) |
| Print one `EXPORT_OK ...` or `EXPORT_FAILED: ...` line | `build-assets.sh` and `/blender-asset` read that verdict |
| Name collision shapes `<name>-colonly.glb` | Godot's glTF importer turns `-colonly` / `-convcolonly` files into collision shapes |

## Accessing the result in Godot

```gdscript
const CRYSTAL_SCENE: PackedScene = preload("res://assets/models/crystal.glb")
var crystal: Node3D = CRYSTAL_SCENE.instantiate()
```

## What cannot be verified here

There is no display in this environment, so the visual result (shape, lighting, materials as seen on screen)
is **NOT ASSESSED** by the pipeline. The checks that *do* run: Blender exits 0 with `EXPORT_OK`, the `.glb` is
valid glTF, and Godot imports it without errors.
