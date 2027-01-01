class_name SkyController
extends Node
## Applies a district mood profile (data/world/world_map.json -> districts[].mood) to the
## WorldEnvironment, the sun light and the sky.
##
## Preferred path: the Godot Skies pack (category "sky" in data/assets/asset_packs.json).
## For each mood tag `sky_preset` it looks for res://assets/sky/godot_skies/<sky_preset>.tres
## (catalog key "preset_<sky_preset>") holding a Sky resource, and swaps it onto the
## environment. When the pack is not imported it falls back to the built-in
## ProceduralSkyMaterial colours of the same mood, so lighting behaves identically through
## the same hook.
##
## Tuned for the Mobile (Vulkan) renderer / Mali-G57: simple depth fog only (no volumetric
## fog), no SSR/SSAO adjustments, one directional light with a single shadow split.

const SKY_PACK := "godot_skies"
const PACK_DIR := "res://assets/sky/godot_skies"

var environment: Environment
var sky_material: ProceduralSkyMaterial
var sun: DirectionalLight3D

var _pack_sky_path := ""
var _last_mood: Dictionary = {}
var _last_district := ""
var _mood_changes := 0
var _pack_hits := 0


func setup(env: Environment, procedural_sky: ProceduralSkyMaterial, sun_light: DirectionalLight3D) -> void:
	environment = env
	sky_material = procedural_sky
	sun = sun_light


## Applies the mood for a district. `district_id` is only used for logging/queries.
func apply_mood(mood: Dictionary, district_id := "") -> void:
	if mood.is_empty():
		return
	_last_mood = mood.duplicate(true)
	_last_district = district_id
	_mood_changes += 1

	var top := Color(str(mood.get("sky_top", "#3f6ea8")))
	var horizon := Color(str(mood.get("sky_horizon", "#c8dceb")))
	var ground_horizon := Color(str(mood.get("ground_horizon", "#6f7f86")))

	# 1) Sky: Godot Skies preset when imported, otherwise the procedural fallback.
	var sky_preset := str(mood.get("sky_preset", ""))
	var pack_path := _find_pack_sky(sky_preset)
	_pack_sky_path = pack_path
	if environment != null:
		if pack_path != "":
			var res: Resource = load(pack_path)
			if res is Sky:
				environment.sky = res
				_pack_hits += 1
		if pack_path == "" or not (environment.sky != null and environment.sky.resource_path == pack_path):
			# Fallback: the procedural sky of this project, driven by the mood colours.
			_pack_sky_path = ""
			if environment.sky == null:
				var fallback_sky := Sky.new()
				fallback_sky.sky_material = sky_material
				environment.sky = fallback_sky
			elif environment.sky.sky_material is ProceduralSkyMaterial and environment.sky.sky_material != sky_material:
				environment.sky.sky_material = sky_material
		if sky_material != null and _pack_sky_path == "":
			sky_material.sky_top_color = top
			sky_material.sky_horizon_color = horizon
			sky_material.ground_horizon_color = ground_horizon
			sky_material.ground_bottom_color = ground_horizon.darkened(0.45)
		environment.ambient_light_energy = float(mood.get("ambient_energy", 0.6))
		var fog_on := bool(Settings.get_value(&"graphics/fog", true))
		environment.fog_enabled = fog_on
		if fog_on:
			environment.fog_light_color = Color(str(mood.get("fog_color", "#cfe2ee")))
			environment.fog_density = float(mood.get("fog_density", 0.0008))
			environment.fog_sky_affect = 0.35
			environment.fog_aerial_perspective = 0.0

	# 2) Sun: elevation / azimuth / energy straight from the mood profile.
	if sun != null:
		var elev := float(mood.get("sun_elevation_deg", 45.0))
		var azim := float(mood.get("sun_azimuth_deg", -35.0))
		sun.rotation_degrees = Vector3(-elev, azim, 0.0)
		sun.light_energy = float(mood.get("sun_energy", 1.2))
		sun.visible = elev > -6.0
		sun.shadow_enabled = bool(Settings.get_value(&"graphics/shadows", true))


func _find_pack_sky(sky_preset: String) -> String:
	if sky_preset == "":
		return ""
	var hit := AssetCatalog.file(SKY_PACK, "preset_" + sky_preset)
	if hit != "":
		return hit
	# Loose files: a pack may ship presets under other names inside its folder.
	for f: String in AssetCatalog.list_dir(PACK_DIR):
		if f.get_extension().to_lower() in ["tres", "res", "tscn", "scn"] and f.get_file().to_lower().contains(sky_preset):
			return f
	return ""


func set_fog_enabled(enabled: bool) -> void:
	if environment != null:
		environment.fog_enabled = enabled and bool(Settings.get_value(&"graphics/fog", true))


func set_shadows_enabled(enabled: bool) -> void:
	if sun != null:
		sun.shadow_enabled = enabled


## True when the current sky comes from the Godot Skies pack.
func is_using_pack() -> bool:
	return _pack_sky_path != ""


func get_sky_source() -> String:
	return _pack_sky_path if _pack_sky_path != "" else "procedural"


func get_stats() -> Dictionary:
	return {
		"source": get_sky_source(),
		"district": _last_district,
		"sky_preset": str(_last_mood.get("sky_preset", "")),
		"time_of_day": str(_last_mood.get("time_of_day", "")),
		"mood_changes": _mood_changes,
		"pack_hits": _pack_hits,
		"fog_enabled": environment.fog_enabled if environment != null else false,
		"sun_energy": sun.light_energy if sun != null else 0.0,
		"sky_top": sky_material.sky_top_color.to_html(false) if sky_material != null else "",
	}
