extends Node
## Settings — presentation settings controller (audio, controls, interface, camera).
##
## Stored in user://settings.cfg. Graphics tiers live in GraphicsConfig (same file,
## [graphics] section). Every change emits `changed(key, value)` so open menus and
## the FPS monitor update live.

signal changed(key: StringName, value: Variant)

const CONFIG_PATH := "user://settings.cfg"
const FPS_MONITOR_MODES: Array[StringName] = [&"off", &"simple", &"advanced", &"detailed"]
const FPS_MONITOR_LABELS: Array[String] = ["Off", "Simple", "Advanced", "Detailed"]

## key -> [section, default value, min, max] (min/max only used for numeric keys)
const DEFAULTS: Dictionary = {
	&"audio/master": ["audio", 0.85, 0.0, 1.0],
	&"audio/music": ["audio", 0.7, 0.0, 1.0],
	&"audio/engine": ["audio", 0.9, 0.0, 1.0],
	&"audio/sfx": ["audio", 0.85, 0.0, 1.0],
	&"audio/ui": ["audio", 0.8, 0.0, 1.0],
	&"controls/steer_sensitivity": ["controls", 1.0, 0.3, 2.0],
	&"controls/invert_free_look_y": ["controls", false, 0, 0],
	&"controls/camera_shake": ["controls", 0.6, 0.0, 1.0],
	&"interface/fps_monitor_mode": ["interface", 1, 0, 3],
	&"interface/fps_monitor_enabled": ["interface", true, 0, 0],
	&"interface/show_hud": ["interface", true, 0, 0],
	&"interface/hud_scale": ["interface", 1.0, 0.7, 1.5],
	&"interface/units_metric": ["interface", true, 0, 0],
	&"interface/hud_opacity": ["interface", 1.0, 0.4, 1.0],
	&"graphics/resolution_scale": ["graphics", 1.0, 0.5, 1.0],
	&"graphics/shadows": ["graphics", true, 0, 0],
	&"graphics/fog": ["graphics", true, 0, 0],
	&"graphics/fps_limit": ["graphics", 60, 0, 240],
	&"graphics/vsync": ["graphics", true, 0, 0],
	&"controls/input_mode": ["controls", 0, 0, 3],
	&"camera/mode": ["camera", 0, 0, 1],
	&"camera/fov_offset": ["camera", 0.0, -15.0, 20.0],
}

var _cfg := ConfigFile.new()
var _cache: Dictionary = {}


func _ready() -> void:
	_cfg.load(CONFIG_PATH)
	for key: StringName in DEFAULTS:
		_cache[key] = _read_key(key)


func _read_key(key: StringName) -> Variant:
	var def: Array = DEFAULTS[key]
	var value: Variant = _cfg.get_value(def[0], String(key).get_slice("/", 1), def[1])
	match typeof(def[1]):
		TYPE_BOOL:
			return bool(value)
		TYPE_INT:
			return clampi(int(value), int(def[2]), int(def[3]))
		TYPE_FLOAT:
			return clampf(float(value), float(def[2]), float(def[3]))
	return value


func _write_key(key: StringName, value: Variant) -> void:
	var def: Array = DEFAULTS[key]
	_cfg.set_value(def[0], String(key).get_slice("/", 1), value)


## Returns the stored value for `key`. The optional `fallback` is returned when the key has
## never been written and is not one of the documented defaults (null when omitted).
func get_value(key: StringName, fallback: Variant = null) -> Variant:
	if _cache.has(key):
		return _cache[key]
	var def: Variant = DEFAULTS.get(key, null)
	if def != null:
		return def[1]
	return fallback


func set_value(key: StringName, value: Variant) -> void:
	if not DEFAULTS.has(key):
		push_warning("Settings: unknown key '%s'" % key)
		return
	var def: Array = DEFAULTS[key]
	var coerced: Variant = value
	match typeof(def[1]):
		TYPE_BOOL:
			coerced = bool(value)
		TYPE_INT:
			coerced = clampi(int(value), int(def[2]), int(def[3]))
		TYPE_FLOAT:
			coerced = clampf(float(value), float(def[2]), float(def[3]))
	if _cache.get(key) == coerced:
		return
	_cache[key] = coerced
	_write_key(key, coerced)
	_cfg.save(CONFIG_PATH)
	changed.emit(key, coerced)
	_apply_side_effects(key)


func _apply_side_effects(key: StringName) -> void:
	if String(key).begins_with("audio/") and has_node("/root/AudioManager"):
		get_node("/root/AudioManager").call(&"apply_volumes")
	match key:
		&"graphics/resolution_scale":
			_apply_resolution_scale()
		&"graphics/fps_limit":
			Engine.max_fps = int(get_value(key))
		&"graphics/vsync":
			_apply_vsync()
		&"graphics/shadows":
			_apply_shadows()
		&"graphics/fog":
			_apply_fog()


func _apply_shadows() -> void:
	var tree := get_tree()
	if tree == null:
		return
	for n: Node in tree.get_nodes_in_group("sun_light"):
		if n is DirectionalLight3D:
			(n as DirectionalLight3D).shadow_enabled = bool(get_value(&"graphics/shadows"))


func _apply_fog() -> void:
	var tree := get_tree()
	if tree == null:
		return
	for n: Node in tree.get_nodes_in_group("world_environment"):
		if n is WorldEnvironment and (n as WorldEnvironment).environment != null:
			(n as WorldEnvironment).environment.fog_enabled = bool(get_value(&"graphics/fog"))


## Pushes the settings that live on the root viewport / engine to the running game.
func apply_runtime() -> void:
	_apply_resolution_scale()
	Engine.max_fps = int(get_value(&"graphics/fps_limit"))
	_apply_vsync()
	_apply_shadows()
	_apply_fog()


func _apply_resolution_scale() -> void:
	var tree := get_tree()
	if tree == null:
		return
	tree.root.scaling_3d_scale = clampf(float(get_value(&"graphics/resolution_scale")), 0.5, 1.0)


func _apply_vsync() -> void:
	var mode := DisplayServer.VSYNC_ENABLED if bool(get_value(&"graphics/vsync")) else DisplayServer.VSYNC_DISABLED
	DisplayServer.window_set_vsync_mode(mode)


func get_fps_monitor_mode() -> int:
	if not bool(get_value(&"interface/fps_monitor_enabled")):
		return 0
	return int(get_value(&"interface/fps_monitor_mode"))


func set_fps_monitor_mode(mode: int) -> void:
	set_value(&"interface/fps_monitor_mode", clampi(mode, 0, 3))
	set_value(&"interface/fps_monitor_enabled", mode > 0)


func fps_monitor_label(mode: int) -> String:
	return FPS_MONITOR_LABELS[clampi(mode, 0, FPS_MONITOR_LABELS.size() - 1)]


func reset_to_defaults() -> void:
	for key: StringName in DEFAULTS:
		set_value(key, DEFAULTS[key][1])
