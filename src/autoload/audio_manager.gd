extends Node
## AudioManager — owns the audio buses and their volumes.
##
## Buses (created on first run if missing): Master → Music, Engine, SFX, UI.
## Volumes come from Settings (`audio/master|music|engine|sfx|ui`, 0..1, linear).
## Gameplay code asks for a bus index via `bus(&"engine")` and routes its own
## players; this singleton does not invent placeholder sounds.

const BUS_NAMES: Array[StringName] = [&"Music", &"Engine", &"SFX", &"UI"]
const SETTING_KEYS: Dictionary = {
	&"Master": &"audio/master",
	&"Music": &"audio/music",
	&"Engine": &"audio/engine",
	&"SFX": &"audio/sfx",
	&"UI": &"audio/ui",
}

var _resolved: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	ensure_buses()
	if has_node("/root/Settings"):
		get_node("/root/Settings").connect(&"changed", _on_setting_changed)
	apply_volumes()


func ensure_buses() -> void:
	for bus_name: StringName in BUS_NAMES:
		if AudioServer.get_bus_index(bus_name) != -1:
			continue
		var idx := AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, &"Master")
		# Compressor on Master keeps engine + nitro + music from clipping on phones.
		if bus_name == &"Engine":
			var comp := AudioEffectCompressor.new()
			comp.threshold = -8.0
			comp.ratio = 3.0
			AudioServer.add_bus_effect(idx, comp)
	if AudioServer.get_bus_effect_count(0) == 0:
		var limiter := AudioEffectLimiter.new()
		limiter.ceiling_db = -0.5
		AudioServer.add_bus_effect(0, limiter)
	_resolved.clear()


func apply_volumes() -> void:
	var settings: Node = get_node_or_null("/root/Settings")
	for bus_name: StringName in SETTING_KEYS:
		var idx := bus_index(bus_name)
		if idx < 0:
			continue
		var linear := 1.0
		if settings != null:
			linear = float(settings.call(&"get_value", SETTING_KEYS[bus_name]))
		AudioServer.set_bus_mute(idx, linear <= 0.001)
		AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(linear, 0.001)))


func bus_index(bus_name: StringName) -> int:
	if not _resolved.has(bus_name):
		_resolved[bus_name] = AudioServer.get_bus_index(bus_name)
	return int(_resolved[bus_name])


func bus(bus_name: StringName) -> int:
	var idx := bus_index(bus_name)
	return idx if idx >= 0 else 0


func _on_setting_changed(key: StringName, _value: Variant) -> void:
	if String(key).begins_with("audio/"):
		apply_volumes()
