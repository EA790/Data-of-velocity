# Velocity — Game Brief

**Engine:** Godot 4.8-stable (mobile/Vulkan renderer, typed GDScript) · **Assets:** Blender 5.3.1 LTS headless (`bpy`) → glTF 2.0 · **Rigor:** minimal
**Full specification:** [`design/velocity-spec.txt`](velocity-spec.txt) (source of truth — this brief is the one-page summary the studio workflow reads).

## Pitch

*Velocity* is an open-world street racing game in the spirit of NFS Most Wanted (2005), Underground 2, Heat and
Forza Horizon. Drive a fictional roster of ten tuner/muscle/super cars through three connected cities, earn cash
and rep in free-roam activities, upgrade in the garage, and climb the **Blacklist 15** ladder from #15 to #1.

- **Targets:** Android (Mali-G57 MC2 baseline) + Desktop x64 behind one unified pipeline driven by the single
  `GraphicsConfig` autoload (`Low / Medium / High / Ultra / Custom`).
- **Look:** muted, grounded AA/AAA palette — dark matte asphalt, charcoal, weathered slate, desaturated accents,
  gold `#D6B26E`. No neon/glow clichés, no real trademarks or badges.
- **Hero car:** **Bram R3 GT** — widebody GT coupe built in Blender from 28–36 lofted parametric cross-sections
  (never boxes/wedges), LOD0 30–50k tris, LOD1 15–20k, LOD2 6–9k, 12 deformable panels, 4 glass, 4 wheels,
  cockpit interior (`Interior_Hi` / `Interior_Lo`), 13 named material slots (spec §3).

## Stack rules

- Typed GDScript for gameplay, UI, phone, data loaders. C++ GDExtension under `native/` only for hot paths
  (M1: skeleton + docs only; vehicle physics is GDScript until the native module is compiled).
- Godot shaders for paint, carbon, wet asphalt, rain, heat haze, speed lines, brake glow, taillight trails.
- All content data lives in JSON under `data/` with schemas in `data/schemas/` — no hardcoded car stats,
  Blacklist requirements or platform capabilities in scene scripts.
- `.blend` sources only under `assets/blender/` (guarded by `.gdignore`).

## Features

- [x] **F1 — Foundation:** project configured for Godot 4.8 mobile renderer, 9 autoloads (`GraphicsConfig`,
      `PlatformCapabilities`, `TelemetryService`, `StoreService` (cash-only Shop/Dealer), `AudioManager`, `NetworkManager`,
      `Settings`, `FpsMonitor`), JSON schemas + data for cars, brands, Blacklist, races, tuning, graphics.
- [x] **F2 — Hero car pipeline:** `build_bram_r3_gt.py` generates the Bram R3 GT in headless Blender, exports
      `assets/models/cars/bram_r3_gt.glb` (`LOD0/LOD1/LOD2/Interior_Hi/Interior_Lo`), self-checks dimensions
      and budgets, renders 3 Cycles CPU previews.
- [x] **F3 — Milestone 1 playable loop:** `src/world/test_track.tscn` with `BaseVehicle` (raycast suspension,
      tire slip, automatic gearbox, nitro, crash deformation), 1st/3rd-person Free Look camera, adaptive HUD,
      FPS monitor (`Off/Simple/Advanced/Detailed`) and the Velocity OS phone overlay (lockscreen + app grid).
- [ ] **F4 — Vehicle physics polish:** weight transfer, multi-surface handling, assists, rewind/soft reset,
      layered engine audio.
- [ ] **F5 — Open world (6 Seahill Cities districts, data-driven):** Coastal Bay, Ironworks, Touge Peaks,
      Hyperway Hub, Old Town Technical, Bayfront Corniche — linked by Path3D highways/bridges and Touge/forest
      corridors (ynkbms Realistic Forest Pack via MultiMeshInstance3D). Defined in `data/world/world_map.json`;
      the chunk streamer and GPS read the config so 4 smaller towns / rural camps can be added later without
      code changes.
- [ ] **F6 — Progression:** Race manager, Circuit/Sprint/Drift/Free-Roam events, Blacklist 15 ladder, garage,
      tuning shop, economy.
- [ ] **F7 — Multiplayer:** LAN (ENet + UDP discovery), online public server + custom rooms, Desktop split-screen.
- [ ] **F8 — Velocity OS apps:** Races, Messages, Invites, Blacklist, Map, Garage, Shop, Dealer, Camera, Settings,
      Save, Radio, Menu — wired to real game systems. Shop and Dealer sell late-game money sinks (car/event
      packs, rare skins, body kits, time-savers) for earned in-game credits only.

## Economy & licensing (locked)

- Velocity is **free and non-commercial**: no real-money purchases, no premium currency, no Play Billing or
  external checkout hooks, no ads. All shop prices are in earned in-game credits.
- Because use is strictly non-commercial, **CC BY-NC-SA 4.0** third-party assets (e.g. LibreCorsa's
  non-commercial cars) are allowed alongside AGPL-3.0-or-later, CC0 and free-asset licences.
- Every imported third-party asset is credited (author, source URL, licence, modifications) in
  `data/credits.json` and shown on the Velocity OS Credits screen.
- Formula 1 / open-wheel cars are excluded from the asset pool.

## Build order

1. Foundation (F1) → hero car asset (F2) → test track loop (F3) — **Milestone 1**.
2. Vehicle physics polish + audio (F4) → one city vertical slice of the open world (F5).
3. Race manager, Blacklist ladder, garage/tuning, economy (F6).
4. Multiplayer LAN/online/split-screen (F7) and Velocity OS app completion (F8).

## How to run

```
tools/bootstrap-tools.sh                        # pre-warm Godot 4.8 + Blender 5.3.1 (cache, not backed up)
tools/asset-pipeline/build-assets.sh            # rebuild bram_r3_gt.glb + previews in Blender
tools/godot --headless --path . --import        # import assets
tools/godot --path .                            # play (needs a display)
```
