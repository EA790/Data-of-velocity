extends CanvasLayer
## FpsMonitor — overlay for the `FPS Monitor` setting: Off | Simple | Advanced | Detailed.
##
## Reads the mode from Settings (`interface/fps_monitor_mode`) and draws via
## FpsMonitorOverlay. Detailed mode adds CPU/RAM/GPU(est)/VRAM/draw-call telemetry
## from TelemetryService. F3 cycles the mode (keyboard/desktop); the Settings menu
## changes it on every platform.

const CYCLE_ACTION := &"fps_monitor_cycle"

var _overlay: FpsMonitorOverlay


func _ready() -> void:
	layer = 90
	process_mode = Node.PROCESS_MODE_ALWAYS
	_overlay = FpsMonitorOverlay.new()
	_overlay.name = "FpsMonitorOverlay"
	add_child(_overlay)
	if has_node("/root/Settings"):
		get_node("/root/Settings").connect(&"changed", _on_setting_changed)
	_apply_mode()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		if key.keycode == KEY_F3:
			var next_mode := (Settings.get_fps_monitor_mode() + 1) % 4
			Settings.set_fps_monitor_mode(next_mode)
			get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	var mode := Settings.get_fps_monitor_mode()
	if mode <= 0:
		return
	_overlay.push_frame(float(TelemetryService.get_sample().get("frame_ms", 0.0)), TelemetryService.get_sample())


func _on_setting_changed(key: StringName, _value: Variant) -> void:
	if key == &"interface/fps_monitor_mode" or key == &"interface/fps_monitor_enabled":
		_apply_mode()


func _apply_mode() -> void:
	if _overlay != null:
		_overlay.set_mode(Settings.get_fps_monitor_mode())


func get_mode() -> int:
	return Settings.get_fps_monitor_mode()
