> **SUPERSEDED — placeholder only.** The real game is **Velocity**; the full specification is
> `design/velocity-spec.txt`. This Crystal Collector brief is the old pipeline-test content and gets replaced
> during Milestone 1 (spec §5 step 1). Do not build features from this file.

# Crystal Collector — Game Brief

**Engine:** Godot 4.8 (GDScript) · **Assets:** Blender 5.3.1 LTS (headless) · **Rigor:** minimal

## Pitch

A tiny 3D collect-'em-up used as the studio's vertical slice: walk a capsule around a dark
arena and collect three glowing crystals built in Blender.

## Core loop

Move → touch a crystal → it disappears and the score rises → collect all three to finish.

| Item | Decision |
|---|---|
| Player | Capsule, WASD / arrow keys, speed 4 m/s, clamped to a 11 × 11 m arena |
| Crystals | 3 instances of `assets/models/crystal.glb`, spin at 1.6 rad/s |
| Pickup | Distance < 0.9 m from the player |
| Win | `score == 3` → `LEVEL_COMPLETE` |
| Look | Dark blue arena, warm capsule, cyan emissive crystal |

## Features

- [x] Move the player around the arena (WASD / arrows)
- [x] Collect the three crystals by walking into them
- [ ] Show the score on screen and a "Level complete" message
- [ ] Title screen with a Start prompt
- [ ] Pickup sound effect

## Build order

1. Score HUD and level-complete message
2. Title screen
3. Pickup sound effect

## Scope: not in this slice

No menus, audio, enemies, save system, or export targets yet.

## Assets

| Asset | Source | Pipeline |
|---|---|---|
| `crystal.glb` (36 tris) | `tools/asset-pipeline/blender/export_crystal.py` | `tools/asset-pipeline/build-assets.sh` → `tools/godot --headless --path . --import` |

## Definition of done for the slice

`tools/godot --headless --path . --quit-after 120` prints `CRYSTAL_COLLECTOR_READY crystals=3`
with no errors, and a player run reports `COLLECTED score=n/3`.
