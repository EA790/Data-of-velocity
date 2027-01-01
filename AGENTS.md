# AGENTS.md — Game Studio operating instructions (Freecode port)

This project is a port of [donchitos/claude-code-game-studios](https://github.com/donchitos/claude-code-game-studios)
(49 agents, 78 skills, studio workflows) to **Freecode Cloud**. The studio content is unchanged and lives
under `.claude/` (paths kept identical so every skill/script reference keeps working). This file is the
adaptation layer: it is what Freecode reads automatically at session start, in place of `CLAUDE.md`.

Engine: **Godot 4.8 / GDScript** (`project.yaml` → `engine.*`). Assets: **Blender 5.3.1 LTS** headless (`bpy`).
The mapping table below is the adaptation; the rules after it are the ones that matter every session.

## The game: VELOCITY — source of truth

**`design/velocity-spec.txt` is the full game specification and supersedes everything older in this repo** (the
Crystal Collector prototype was only a pipeline test). Read it in full before any game work: it holds the reset
plan, the repository structure, the complete Blender 5.3.1 modeling brief for the hero car **Bram R3 GT**, the
systems/content requirements, Milestone 1's definition of done, and the "what NOT to do" rules.

The non-negotiables, restated so they are never missed:

- **Game:** *Velocity* — open-world street racing (NFS Most Wanted 2005 + Underground 2 + Heat + Forza Horizon DNA).
- **Stack:** Godot 4.8-stable · typed GDScript for gameplay/UI/data · C++ GDExtension under `native/` only for hot
  paths (raycast suspension/tire slip, crash mesh deformation, A* road/chunk streaming, CPU/RAM/GPU/VRAM telemetry)
  · Godot shaders for car paint, wet asphalt, rain, heat haze, speed lines, brake glow, taillight trails
  · Blender 5.3.1 LTS headless (`bpy`) → glTF 2.0 `.glb` → Godot · JSON/TOML data under `data/` — **no hardcoded
  car stats, Blacklist data or platform capabilities in scene scripts**.
- **Targets:** Android (Mali-G57 MC2 baseline) + Desktop x64, behind ONE unified pipeline driven by the single
  `GraphicsConfig` autoload (`Low / Medium / High / Ultra / Custom`). Split-Screen is Desktop-only (2–4 players,
  SubViewport); Mobile gets LAN + Online.
- **Content:** 10 fictional cars/brands starting with `bram_r3_gt` · Blacklist 15 (`data/blacklist/blacklist_15.json`,
  #15 → #1) · 3 connected cities (Coastal Bay, Ironworks, Touge Peaks) with chunk streaming + A* GPS · free-roam
  activities (Speed Traps, Speed Zones, Drift Zones, Danger Signs, Skill Chains, Photo Mode) · Velocity OS phone
  (slide-up Tween, lockscreen with real system time, app grid; pauses offline, overlays online/LAN) · adaptive HUD ·
  telemetry footer + FPS Monitor `Off | Simple | Advanced | Detailed` · optional non-forced StoreService.
- **Look:** muted, grounded AA/AAA palette (dark matte asphalt, charcoal, weathered slate, desaturated per-screen
  accents; gold `#D6B26E` accent). No bright neon/glow clichés. No real-world trademarks or badges.
- **Bram R3 GT (hero car) is NOT a box/wedge:** parametric lofted cross-sections (28–36 stations), real circular
  wheel arches, bolted widebody flares, quad projectors, kidney grilles, Hofmeister kink, GT wing, 12 separately
  named deformable panels + 4 glass + 4 wheel nodes + `SteeringWheel`, LOD0 30–50k tris (Interior_Hi 8–15k),
  LOD1 15–20k, LOD2 6–9k, exported to `assets/models/cars/bram_r3_gt.glb`, source `assets/blender/bram_r3_gt.blend`.
  Exact dimensions/proportions and material slot names are in the spec §3.
- **Blender rules:** no deprecated 4.x APIs; keep `assets/blender/.gdignore` so Godot never scans raw `.blend`;
  use `tools/blender` (pinned 5.3.1).
- **Agents/skills for game work:** `godot-specialist`, `godot-gdscript-specialist`, `godot-gdextension-specialist`,
  `godot-shader-specialist`, and the `blender-specialist` agent / `/blender-asset` skill.

**Status (2027-01-01):** the spec is saved; **Milestone 1 has not started**. The Crystal Collector placeholder
(`src/main.tscn`, `src/main.gd`, `tools/asset-pipeline/blender/export_crystal.py`, `design/game-brief.md`) is still
in the repo and is meant to be archived, removed and replaced per spec §5 step 1 — do that only when the user says
go. `design/game-brief.md` still describes Crystal Collector until the Milestone 1 rewrite.

## First action every session: pre-warm the tools

The Linux tool cache (`~/.cache/freecode-tools`: Godot 4.8 + Blender 5.3.1, ~1.4 GB) is **not backed up** — it is
wiped whenever the workspace recycles, so it is cold again at the start of a session. Nobody should have to
remember `tools/bootstrap-tools.sh`, so the assistant runs it as the **first action of any session that will touch
Godot or Blender**:

```bash
test -x ~/.cache/freecode-tools/godot-4.8/godot \
  && test -x ~/.cache/freecode-tools/blender-5.3.1/blender-5.3.1-linux-x64/blender \
  || (nohup bash tools/bootstrap-tools.sh >/tmp/bootstrap.log 2>&1 &)
```

Cold it takes ~30 s (runs in the background while other work starts); warm it returns in under a second. Tell the
user it is fetching in the background, don't block on it. If a build does start before the fetch has finished,
the wrappers serialize on `$CACHE/.fetch.lock`: the build waits for the download in progress (up to ~25 s cold)
and then runs — it never starts a duplicate download or fails on a half-written binary. Even without this step nothing fails: `tools/godot` and
`tools/blender` fetch their own pinned binary on first use — the bootstrap only keeps that wait out of the first
build. Never copy the binaries into the project to "protect" them (they exceed the backup budget, and the wrappers
already make losing them harmless).

## The one thing that is different: tools

The studio was written for Claude Code's tool names. Here is the translation:

| Studio text says | Use here |
|---|---|
| `Read` / `Glob` / `Grep` | `read`, `list`, `shell` with `rg` |
| `Write` / `Edit` | `write`, `edit` |
| `Bash` (`bash .claude/scripts/...`) | `shell` (90 s limit, project cwd). Long jobs: background with `nohup ... &` and poll |
| `Task` / spawn agent (`subagent_type: godot-specialist`) | `subagent` (agent: `general`, description: agent name). Put the **entire content of `.claude/agents/<name>.md`** plus the task into the prompt — there is no agent registry |
| `Skill()` / `/skill-name` | Read `.claude/skills/<name>/SKILL.md` and follow it. The user types `/prototype` in chat meaning "run that skill" |
| `AskUserQuestion` | `question` tool (multiple choice) or a plain chat question |
| `TodoWrite` | `todowrite` |
| `CLAUDE.md` auto-load | `AGENTS.md` (this file). `CLAUDE.md` is kept for the studio's own references |
| `@.claude/docs/x.md` imports | Not auto-expanded — open the file when the task needs it |
| `model: opus/sonnet/haiku` | Ignored. One model runs here; the model selector is `/models` |
| `allowed-tools:` frontmatter, `settings.json` permissions/deny lists | Not enforced by the platform. Treat them as **behaviour rules**: never `rm -rf`, never force-push/reset --hard, never commit without being asked, never touch `.env` |
| Hooks (`SessionStart`, `PreToolUse`, `PostToolUse`, …) | Do not run automatically. Run the ones that apply by hand, e.g. `bash .claude/hooks/session-start.sh`, `bash .claude/hooks/validate-write.sh` before/after edits, `validate-commit.sh` before committing |
| `$CLAUDE_PROJECT_DIR` | Not set. Use the project root `.` (or export it yourself) |
| `!`-prefixed bash lines at the top of a `SKILL.md` | Not pre-expanded. Run that command yourself with `CLAUDE_SKILL_DIR=.claude/skills/<name>` |
| statusline, worktrees, `/clear` | Not applicable |

The studio's own bash helpers (`bash .claude/scripts/project-state.sh`, `config-set.sh`, `yaml-helper.sh`, …)
run as-is in `shell`.

## Tools that do work here

- **Tool cache is not backed up.** `~/.cache/freecode-tools` (Godot 4.8 + Blender 5.3.1, ~1.4 GB) is wiped whenever the
  workspace is recycled; the project itself (8.9 MB) is what persists. Nothing is lost: `tools/godot` and
  `tools/blender` re-download their pinned binary on first use. After a fresh workspace run
  `tools/bootstrap-tools.sh` once (~30 s here) so the first build does not pay the fetch.
- **Godot**: `tools/godot …` (pinned 4.8-stable, cached in `~/.cache/freecode-tools`, fetched on first use).
  - Import assets: `tools/godot --headless --path . --import`
  - Smoke run: `tools/godot --headless --path . --quit-after 120`
  - No display exists here, so the game cannot be *seen* by opening a window. Render checks need a real
    display; say so rather than claiming the visuals were verified.
- **Blender**: `tools/blender --background --factory-startup --python-exit-code 1 --python <script>` (pinned 5.3.1, same cache)
  - Rebuild all authored assets: `tools/asset-pipeline/build-assets.sh`
  - Pattern: one script per asset under `tools/asset-pipeline/blender/` → writes `assets/blender/<name>.blend`
    (source) and `assets/models/<name>.glb` (Godot import).
  - **`assets/blender/` must keep its `.gdignore`** — a `.blend` inside Godot's scan makes `--import` silently
    skip the whole project. That was a real bug here; don't remove the file.
  - This Linux image has no `xz`, so `tools/blender` unpacks with Python `tarfile`. Keep using the wrapper.
- **Godot project root is the repo root** (`project.godot`), code in `src/`, assets in `assets/`
  (per `.claude/engines/engines.tsv`).
- Runtime tooling (Blender/Godot) needs the **Linux VM workspace**; `shell` already runs there.

## Studio rules that still apply

From `CLAUDE.md` and `.claude/docs/coordination-rules.md` (read on demand):
- **Question → Options → Decision → Draft → Approval.** Ask "May I write this to `<path>`?" before creating or
  editing project files beyond the exempt ones (session-state appends, agent memory). Show drafts/summaries.
- No commits unless the user asks. No destructive commands.
- `production/session-state/active.md` is the session checkpoint — read it first after a context reset.
- Helpers emit observations, not verdicts.
- New project content goes where `.claude/docs/directory-structure.md` says: `design/` (design docs),
  `docs/` (technical), `production/` (sprints), `tests/`, `tools/`, `assets/`, `src/`.
- Config is `project.yaml` (engine is already set). Change it with `bash .claude/scripts/config-set.sh KEY VALUE`
  (`--dry-run` first), not by hand. Mode knobs (`modes.rigor`, …) belong to `/start` and `/project-settings`.

## What is already built

- `design/game-brief.md` — one-page brief for the vertical slice (**Crystal Collector**).
- Godot 4.8 project: `project.godot`, `src/main.tscn`, `src/main.gd` (WASD/arrows move the player, touch a
  crystal to collect it; prints `CRYSTAL_COLLECTOR_READY crystals=3` and `COLLECTED score=n/3`).
- Blender pipeline: `tools/asset-pipeline/blender/export_crystal.py` → `assets/models/crystal.glb` (36 tris),
  source `assets/blender/crystal.blend`.
- Port extensions added for this port: `.claude/agents/blender-specialist.md`,
  `.claude/skills/blender-asset/SKILL.md` (`/blender-asset <name>`), `docs/blender-pipeline.md`,
  `docs/engine-reference/blender/VERSION.md`.
- Version references: `docs/engine-reference/godot/VERSION.md` (4.8, with 4.7 → 4.8 migration notes).

## Next steps a user is likely to ask for

- `/start` or `/next-step` for the guided studio flow (follow the SKILL.md, ask questions with `question`).
- `/blender-asset` to add a new Blender-authored asset, then `tools/asset-pipeline/build-assets.sh`,
  then `tools/godot --headless --path . --import`.
- `/dev-story`, `/prototype`, `/setup-engine`, team pipelines — the skills read `project.yaml` themselves.
