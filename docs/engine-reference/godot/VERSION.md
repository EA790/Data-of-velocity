# Godot Engine — Version Reference

| Field | Value |
|-------|-------|
| **Engine Version** | Godot 4.8 |
| **Installed at pin time** | 4.8.stable.official.6b1d9928d — probed via `tools/godot --headless --version`, 2027-01-01 |
| **Release Date** | December 2026 |
| **Project Pinned** | 2027-01-01 (upgraded 4.7 → 4.8; see Migration Notes below) |
| **Last Docs Verified** | 2027-01-01 (4.8 migration guide, docs.godotengine.org/en/4.8); 2026-10-21 (Windows driver default and Compositor, against Godot source); 2026-10-17 (release timeline and 4.7 changes); 2026-02-12 (4.4-4.6 content) |
| **LLM Knowledge Cutoff** | May 2025 |

## Knowledge Gap Warning

May 2025 is a floor for every model the studio runs on: a newer model may know more, but check this folder first.

The LLM's training data likely covers Godot up to ~4.3. Versions 4.5, 4.6
and 4.7 were released after the cutoff and introduced significant changes that
the model does NOT know about; 4.4 came out shortly before it and may be thinly
covered. Always cross-reference this directory before suggesting Godot API calls.

## Installed-Version Gap Warning

The warning above is one-directional — it covers the **model** knowing less than
this pin. The reverse gap is real and `/setup-engine` §3 creates it deliberately
("pin the newer one and upgrade later"): this reference can sit **ahead of the
installed editor**, and an agent citing it correctly then emits APIs that do not
compile locally. **Check `Installed at pin time` above before trusting a
version-qualified claim** — `NOT DETERMINED` means the gap is unknown, not absent.

## Post-Cutoff Version Timeline

| Version | Release | Risk Level | Key Theme |
|---------|---------|------------|-----------|
| 4.5 | Sep 2025 | HIGH | Accessibility (AccessKit), variadic args, @abstract, shader baker, SMAA |
| 4.6 | Jan 2026 | HIGH | Jolt default, glow rework, IK restored |
| 4.7 | Jun 2026 | HIGH | AreaLight3D, HDR output, Asset Store replaces the Asset Library, VirtualJoystick, Jolt soft-body and world-boundary changes, typed-return overrides |
| 4.8 | Dec 2026 | HIGH | Texture streaming, Trail3D, floating editors, Android SDK manager, editor docks; `Node3D._enter_world` / `_exit_world` removed, `ScriptEditor` is an `EditorDock`, `LookAtModifier3D.is_interpolating()` fixed (returns the opposite of 4.7), bone followers default physics interpolation off |

## Before the Cutoff

4.4 (Mar 2025, Jolt option, FileAccess return types) predates the May 2025
cutoff; the Knowledge Gap Warning still applies to it.

Dates from https://github.com/godotengine/godot/releases, checked 2026-10-17:
4.4 Mar 3 2025, 4.5 Sep 15 2025, 4.6 Jan 26 2026, 4.7 Jun 18 2026, 4.7.2 Aug 18
2026. Migration guides and release notes: `breaking-changes.md` § Sources.

## Migration Notes — 4.7 → 4.8 (2027-01-01)

Migration guide: https://docs.godotengine.org/en/4.8/tutorials/migrating/upgrading_to_godot_4.8.html

Key breaking changes (full table in `breaking-changes.md`):
- `Node3D._enter_world` / `_exit_world` removed — use `NOTIFICATION_ENTER_WORLD` / `NOTIFICATION_EXIT_WORLD`
- `LookAtModifier3D.is_interpolating()` used to return the opposite of the truth; now fixed — code written around the old value is wrong
- Bone follower classes: physics interpolation off by default
- `ScriptEditor` is now an `EditorDock` (editor plugins only)
- `Image.compress` / `compress_from_channels`: `astc_format` parameter replaced by `profile` (**GDScript breaks** where used)
- `ClassDB.can_instantiate()` ignores global script classes — use `ProjectSettings.get_global_class_list()`
- Android custom build folder layout changed; GDExtension classes cannot shadow parent members

Pre-upgrade audit of `src/` (2027-01-01): **no deprecated API usage found** — only
`Input.get_vector`, `Vector3.clamp`, `Node3D.rotate_y`, `Vector3.distance_to` and
`PackedScene.instantiate` are used, none touched by 4.8. Upgrade is low-risk.
Post-upgrade verification: `tools/godot --headless --path . --import` and
`--quit-after 120` both clean on 4.8.stable.
