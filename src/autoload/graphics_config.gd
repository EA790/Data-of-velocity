extends Node
## GraphicsConfig — single owner of Velocity's unified rendering pipeline.
##
## Presets live in data/graphics/graphics_presets.json (Low / Medium / High / Ultra)
## and are applied through ONE renderer (the project's `mobile` Vulkan renderer).
## This autoload never switches renderers; it only scales quality tiers, and it
## never picks a platform preset from a scene script.

signal preset_changed(preset: StringName, values: Dictionary)
signal values_changed(values: Dictionary)

const DATA_PATH := "res://data/graphics/graphics_presets.json"
const CONFIG_PATH := "user://settings.cfg"
const SECTION := "graphics"
const TIER_ORDER: Array[StringName] = [&"low", &"medium", &"high", &"ultra", &"custom"]
const TIER_LABELS: Dictionary = {
	&"low": "Low", &"medium": "Medium", &"high": "High", &"ultra": "Ultra", &"custom": "Custom",
}
const VALUE_KEYS: Array[StringName] = [
	&"render_scale", &"reflections", &"shadows", &"shadow_distance_m", &"ao", &"aa",
	&"motion_blur", &"particle_density", &"texture_quality", &"draw_distance_m", &"mirror_quality",
]

## Quality-tier groups that world/camera code can join to receive live updates.
const GROUP_SUN_LIGHT := &"sun_light"
const GROUP_MAIN_CAMERA := &"main_camera"
const GROUP_WORLD_ENVIRONMENT := &"world_environment"

var _presets: Dictionary = {}
var _default_mobile: StringName = &"medium"
var _default_desktop: StringName = &"high"
var _tier: StringName = &"medium"
var _base_tier: StringName = &"medium"
var _values: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load_data()
	_load_user()
	apply()


func _load_data() -> void:
	var text := FileAccess.get_file_as_string(DATA_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("GraphicsConfig: cannot parse %s" % DATA_PATH)
		_default_mobile = &"low"
		_default_desktop = &"medium"
		return
	var data: Dictionary = parsed
	_presets = data.get("presets", {})
	_default_mobile = StringName(data.get("default_mobile", "medium"))
	_default_desktop = StringName(data.get("default_desktop", "high"))
	_base_tier = _default_mobile if _is_mobile_platform() else _default_desktop
	_tier = _base_tier
	_values = _preset_values(_base_tier).duplicate(true)


func _is_mobile_platform() -> bool:
	# Checked directly (not through PlatformCapabilities) because autoloads are
	# instantiated in order and that singleton may not exist yet.
	return OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios")


func _preset_values(tier: StringName) -> Dictionary:
	var raw: Variant = _presets.get(String(tier), {})
	if typeof(raw) != TYPE_DICTIONARY:
		return {}
	var out: Dictionary = {}
	for key: StringName in VALUE_KEYS:
		if raw.has(String(key)):
			out[key] = raw[String(key)]
	return out


func _load_user() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return
	var saved_tier := StringName(str(cfg.get_value(SECTION, "preset", String(_base_tier))))
	if TIER_ORDER.has(saved_tier):
		_tier = saved_tier
	var saved_values: Variant = cfg.get_value(SECTION, "custom_values", null)
	if _tier == &"custom":
		if typeof(saved_values) == TYPE_DICTIONARY:
			_values = _preset_values(&"high")
			for key: StringName in VALUE_KEYS:
				if saved_values.has(String(key)):
					_values[key] = saved_values[String(key)]
		else:
			_tier = _base_tier
			_values = _preset_values(_base_tier).duplicate(true)
	else:
		_values = _preset_values(_tier).duplicate(true)


func _save_user() -> void:
	var cfg := ConfigFile.new()
	cfg.load(CONFIG_PATH)
	cfg.set_value(SECTION, "preset", String(_tier))
	cfg.set_value(SECTION, "custom_values", _custom_storage())
	cfg.save(CONFIG_PATH)


func _custom_storage() -> Dictionary:
	var out: Dictionary = {}
	for key: StringName in VALUE_KEYS:
		if _values.has(key):
			out[String(key)] = _values[key]
	return out


# ---------------------------------------------------------------- public API

func get_tier() -> StringName:
	return _tier


func get_tier_label() -> String:
	return str(TIER_LABELS.get(_tier, String(_tier)))


func get_base_tier() -> StringName:
	return _base_tier


## Current effective value of a quality key, e.g. `get_value(&"render_scale")`.
func get_value(key: StringName, fallback: Variant = null) -> Variant:
	return _values.get(key, fallback)


func get_values() -> Dictionary:
	return _values.duplicate()


## Switch to a named tier (`low`, `medium`, `high`, `ultra`). Persists and applies.
func set_tier(tier: StringName) -> bool:
	if not _presets.has(String(tier)) and tier != &"custom":
		push_warning("GraphicsConfig: unknown tier '%s'" % tier)
		return false
	if tier == &"custom":
		return set_custom({})
	_tier = tier
	_values = _preset_values(tier).duplicate(true)
	_after_change()
	_save_user()
	return true


## Custom tier: start from the current tier (or the given base) and override keys.
func set_custom(overrides: Dictionary) -> bool:
	var base := _tier if _tier != &"custom" else _base_tier
	var merged := _preset_values(base)
	for key: StringName in VALUE_KEYS:
		if overrides.has(key):
			merged[key] = overrides[key]
		elif overrides.has(String(key)):
			merged[key] = overrides[String(key)]
	_tier = &"custom"
	_values = merged
	_after_change()
	_save_user()
	return true


## Change one key. Any key that differs from a stock preset switches the tier to Custom.
func set_value(key: StringName, value: Variant) -> void:
	if not VALUE_KEYS.has(key):
		push_warning("GraphicsConfig: unknown key '%s'" % key)
		return
	if _values.get(key) == value:
		return
	_values[key] = value
	if _tier != &"custom":
		# Pick the nearest stock preset as the base so unset keys stay coherent.
		if _preset_values(_tier).get(key) != value:
			_tier = &"custom"
	_after_change()
	_save_user()


func reset_to_platform_default() -> void:
	set_tier(_base_tier)


func _after_change() -> void:
	apply()
	preset_changed.emit(_tier, get_values())
	values_changed.emit(get_values())


# ---------------------------------------------------------------- engine hooks

## Push the current tier into the engine + any nodes in the hook groups.
func apply() -> void:
	var viewport := get_viewport()
	if viewport != null:
		_apply_viewport(viewport)
	_apply_shadows()
	_apply_scene_hooks()


func _apply_viewport(viewport: Viewport) -> void:
	var scale_value := clampf(float(_values.get(&"render_scale", 1.0)), 0.5, 1.5)
	viewport.scaling_3d_scale = scale_value
	viewport.scaling_3d_mode = (
		Viewport.SCALING_3D_MODE_FSR
		if scale_value < 0.999
		else Viewport.SCALING_3D_MODE_BILINEAR
	)
	match str(_values.get(&"aa", "fxaa")):
		"off":
			viewport.msaa_3d = Viewport.MSAA_DISABLED
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		"fxaa":
			viewport.msaa_3d = Viewport.MSAA_DISABLED
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		"msaa2x":
			viewport.msaa_3d = Viewport.MSAA_2X
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		"msaa4x":
			viewport.msaa_3d = Viewport.MSAA_4X
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		_:
			viewport.msaa_3d = Viewport.MSAA_DISABLED
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA


func _apply_shadows() -> void:
	var atlas := 1024
	var filter := RenderingServer.SHADOW_QUALITY_SOFT_LOW
	match str(_values.get(&"shadows", "medium")):
		"off":
			atlas = 512
			filter = RenderingServer.SHADOW_QUALITY_HARD
		"low":
			atlas = 1024
			filter = RenderingServer.SHADOW_QUALITY_SOFT_LOW
		"medium":
			atlas = 2048
			filter = RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM
		"high":
			atlas = 4096
			filter = RenderingServer.SHADOW_QUALITY_SOFT_HIGH
	RenderingServer.directional_shadow_atlas_set_size(atlas, true)
	RenderingServer.directional_soft_shadow_filter_set_quality(filter)


## Nodes join GROUP_SUN_LIGHT / GROUP_MAIN_CAMERA / GROUP_WORLD_ENVIRONMENT to receive
## updates live (and should also call the matching `apply_to_*` helper on _ready).
func _apply_scene_hooks() -> void:
	var tree := get_tree()
	if tree == null:
		return
	if not tree.node_added.is_connected(_on_node_added):
		tree.node_added.connect(_on_node_added)
	for node: Node in tree.get_nodes_in_group(GROUP_SUN_LIGHT):
		apply_to_sun(node)
	for node: Node in tree.get_nodes_in_group(GROUP_MAIN_CAMERA):
		apply_to_camera(node)
	for node: Node in tree.get_nodes_in_group(GROUP_WORLD_ENVIRONMENT):
		apply_to_environment(node)


func _on_node_added(node: Node) -> void:
	if node.is_in_group(GROUP_SUN_LIGHT):
		apply_to_sun(node)
	if node.is_in_group(GROUP_MAIN_CAMERA):
		apply_to_camera(node)
	if node.is_in_group(GROUP_WORLD_ENVIRONMENT):
		apply_to_environment(node)


func apply_to_sun(node: Node) -> void:
	if node is DirectionalLight3D:
		var sun: DirectionalLight3D = node
		var shadows_on := str(_values.get(&"shadows", "medium")) != "off"
		sun.shadow_enabled = shadows_on
		sun.directional_shadow_max_distance = float(_values.get(&"shadow_distance_m", 70.0))


func apply_to_camera(node: Node) -> void:
	if node is Camera3D:
		var cam: Camera3D = node
		cam.far = maxf(float(_values.get(&"draw_distance_m", 600.0)), 50.0)


func apply_to_environment(node: Node) -> void:
	if node is WorldEnvironment and (node as WorldEnvironment).environment != null:
		var env: Environment = (node as WorldEnvironment).environment
		var ao_on: bool = bool(_values.get(&"ao", false))
		env.ssao_enabled = ao_on
		env.glow_enabled = str(_values.get(&"reflections", "off")) != "off"


## Scale factor (0.1–2.0) for particle emitters that are not in a group.
func particle_scale() -> float:
	return clampf(float(_values.get(&"particle_density", 1.0)), 0.1, 2.0)


func mirror_quality() -> String:
	return str(_values.get(&"mirror_quality", "medium"))


func texture_quality() -> String:
	return str(_values.get(&"texture_quality", "medium"))
