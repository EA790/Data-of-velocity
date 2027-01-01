class_name VelocityHUD
extends CanvasLayer
## Adaptive driving HUD: gauge cluster (speed, gear, RPM, nitro) plus control prompts
## that adapt to the input device reported by PlatformCapabilities (keyboard/controller
## glyphs on desktop, touch buttons on mobile). Muted palette, gold accent.

const COLOR_PANEL := Color(0.075, 0.082, 0.10, 0.82)
const COLOR_EDGE := Color(0.24, 0.25, 0.29, 0.9)
const COLOR_TEXT := Color(0.92, 0.92, 0.90)
const COLOR_DIM := Color(0.58, 0.60, 0.64)
const COLOR_GOLD := Color(0.839, 0.698, 0.431)
const COLOR_RED := Color(0.72, 0.32, 0.26)
const COLOR_NITRO := Color(0.46, 0.62, 0.78)

## Emitted when the minimap is clicked/tapped (open_world opens Velocity OS on the Map).
signal minimap_pressed
## Emitted by the "RESET TO ROAD" button shown while the car is broken_down.
signal reset_requested

var vehicle: BaseVehicle
var camera_rig: VelocityCameraRig
var _unit_label: Label
var _minimap: HudMinimap
var _minimap_panel: PanelContainer
var _reset_button: Button
var _hint_icons: HBoxContainer
var _world_map: WorldMap
var _gps_route: Dictionary = {}
var _gps_target_id := ""
var _gps_here_id := ""

var _root: Control
var _speed_label: Label
var _gear_label: Label
var _car_label: Label
var _cam_label: Label
var _rpm_fill: ColorRect
var _rpm_back: ColorRect
var _nitro_fill: ColorRect
var _nitro_back: ColorRect
var _nitro_label: Label
var _hint_panel: PanelContainer
var _hint_label: Label
var _touch_layer: Control
var _boost_flash: ColorRect
var _touch_buttons: Array[Button] = []
var _refresh_timer: float = 0.0
var _info_panel: PanelContainer
var _gauge_panel: PanelContainer
var _gps_label: Label


func _ready() -> void:
	layer = 5
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_build()
	Settings.changed.connect(_on_setting_changed)
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_on_viewport_resized):
		vp.size_changed.connect(_on_viewport_resized)
	_apply_scale()
	_refresh_platform_controls()


## Optional GPS prompt shown under the car/camera readout (set by the open world).
func set_gps_text(text: String) -> void:
	if _gps_label != null and is_instance_valid(_gps_label):
		_gps_label.text = text
		_gps_label.visible = text != ""


## GPS prompt currently displayed ("" when hidden).
func get_gps_text() -> String:
	return _gps_label.text if _gps_label != null and is_instance_valid(_gps_label) else ""


## Clickable minimap control (for tests / open_world wiring).
func get_minimap() -> HudMinimap:
	return _minimap


## Wires the world map into the minimap (district pins + connector network).
func set_world_map(map: WorldMap) -> void:
	_world_map = map
	if _minimap != null:
		_minimap.set_world_map(map)


## Feeds the active GPS route + player arrow into the minimap.
func set_gps_route(route: Dictionary, target_id: String = "", here_id: String = "", player_pos: Vector3 = Vector3.ZERO, heading: Vector3 = Vector3.FORWARD) -> void:
	_gps_route = route
	_gps_target_id = target_id
	_gps_here_id = here_id
	if _minimap != null:
		_minimap.set_gps_route(route, target_id, here_id, player_pos, heading)


## Shows/hides the touch-friendly "RESET TO ROAD" prompt.
func show_reset_prompt(show_prompt: bool) -> void:
	if _reset_button != null and is_instance_valid(_reset_button):
		_reset_button.visible = show_prompt
		if show_prompt:
			_reset_button.grab_focus()


func is_reset_prompt_visible() -> bool:
	return _reset_button != null and is_instance_valid(_reset_button) and _reset_button.visible


## Speed unit label currently shown ("KM/H" or "MPH").
func get_unit_label() -> String:
	return _unit_label.text if _unit_label != null and is_instance_valid(_unit_label) else ""


## True when the on-screen touch buttons are currently shown (Controls -> Input mode).
func are_touch_controls_visible() -> bool:
	return _touch_layer != null and is_instance_valid(_touch_layer) and _touch_layer.visible


## Current HUD opacity multiplier (Interface -> HUD opacity).
func get_opacity() -> float:
	return _root.modulate.a if _root != null and is_instance_valid(_root) else 1.0


## Viewport-space rectangles of every HUD element for bounds checks.
func get_screen_bounds() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for c: Control in [_info_panel, _gauge_panel, _hint_panel, _minimap_panel]:
		if c == null or not is_instance_valid(c) or not c.is_visible_in_tree():
			continue
		if c == _minimap_panel and (_minimap == null or _minimap_panel.size.x < 10.0):
			continue
		var gt := c.get_global_transform()
		var sc := gt.get_scale()
		out.append(Rect2(gt.origin, c.size * Vector2(absf(sc.x), absf(sc.y))))
	if _touch_layer != null and _touch_layer.visible:
		for b: Button in _touch_buttons:
			if not is_instance_valid(b) or not b.is_visible_in_tree():
				continue
			var gt := b.get_global_transform()
			var sc := gt.get_scale()
			out.append(Rect2(gt.origin, b.size * Vector2(absf(sc.x), absf(sc.y))))
	if _reset_button != null and is_instance_valid(_reset_button) and _reset_button.is_visible_in_tree():
		var gt2 := _reset_button.get_global_transform()
		var sc2 := gt2.get_scale()
		out.append(Rect2(gt2.origin, _reset_button.size * Vector2(absf(sc2.x), absf(sc2.y))))
	return out


func _on_viewport_resized() -> void:
	_layout()


## Places the HUD panels inside the viewport (and outside mobile safe-area insets).
## `forced_size` lets tests lay out against another resolution.
func _layout(forced_size := Vector2.ZERO) -> void:
	if _root == null or _info_panel == null or _gauge_panel == null or _hint_panel == null:
		return
	var vp := get_viewport()
	var size := forced_size
	if size.x <= 0.0 or size.y <= 0.0:
		size = vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	var s := maxf(0.1, _root.scale.x)
	var local := size / s
	var safe := _safe_margins() / s
	# Small landscape phones: shrink the panels so the gauge and prompt panel never overlap.
	var k := clampf(minf(size.x / 1280.0, size.y / 720.0), 0.55, 1.0)
	var pad := 24.0
	_info_panel.scale = Vector2(k, k)
	_info_panel.position = Vector2(safe.x + pad / s, safe.y + 20.0 / s)
	var gauge_size := Vector2(316.0, 154.0)
	_gauge_panel.scale = Vector2(k, k)
	_gauge_panel.position = Vector2(local.x - safe.z - (pad + gauge_size.x * k) / s, local.y - safe.w - (pad + gauge_size.y * k) / s)
	var hint_h := 92.0
	var hint_w := clampf(local.x - safe.x - safe.z - (pad * 3.0 + gauge_size.x * k) / s, 180.0 / s, 616.0 / s)
	_hint_panel.position = Vector2(safe.x + pad / s, local.y - safe.w - (pad + hint_h) / s)
	_hint_panel.size = Vector2(hint_w, hint_h / s)

	# --- top-right: clickable minimap (below the CAM/PHONE touch buttons on touch) ---
	if _minimap_panel != null:
		var mm := 176.0 * k
		var top_pad := 20.0 if not _effective_touch() else 92.0
		_minimap_panel.scale = Vector2(k, k)
		_minimap_panel.position = Vector2(local.x - safe.z - (pad + mm + 12.0) / s, safe.y + top_pad / s)

	# --- centre: touch-friendly RESET TO ROAD button (only visible while broken_down) ---
	if _reset_button != null:
		var bw := clampf(local.x - safe.x - safe.z - 48.0 / s, 240.0 / s, 440.0 / s)
		var bh := 58.0 / s
		_reset_button.size = Vector2(bw, bh)
		_reset_button.position = Vector2((local.x - bw) * 0.5, local.y * 0.64)


## Safe-area margins in viewport pixels: Vector4(left, top, right, bottom).
func _safe_margins() -> Vector4:
	var m := Vector4(12.0, 8.0, 12.0, 12.0)
	if DisplayServer.get_name() == "headless" or not OS.has_feature("mobile"):
		return m
	var safe := DisplayServer.get_display_safe_area()
	var screen := DisplayServer.screen_get_size()
	var vp := get_viewport()
	if screen.x <= 0 or screen.y <= 0 or safe.size.x <= 0 or safe.size.y <= 0 or vp == null:
		return m
	var win := vp.get_visible_rect().size
	var sx := win.x / float(screen.x)
	var sy := win.y / float(screen.y)
	m.x = maxf(12.0, float(safe.position.x) * sx)
	m.y = maxf(8.0, float(safe.position.y) * sy)
	m.z = maxf(12.0, float(screen.x - safe.end.x) * sx)
	m.w = maxf(12.0, float(screen.y - safe.end.y) * sy)
	return m


func bind(target_vehicle: BaseVehicle, target_camera: VelocityCameraRig) -> void:
	vehicle = target_vehicle
	camera_rig = target_camera
	if camera_rig != null and not camera_rig.mode_changed.is_connected(_on_camera_mode_changed):
		camera_rig.mode_changed.connect(_on_camera_mode_changed)
	_on_camera_mode_changed(int(camera_rig.mode) if camera_rig != null else 0)


func _build() -> void:
	_root = Control.new()
	_root.name = "HudRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	# Boost tint: very subtle edge vignette flash while nitro is active.
	_boost_flash = ColorRect.new()
	_boost_flash.color = Color(0.46, 0.62, 0.78, 0.0)
	_boost_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_boost_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_boost_flash)

	# --- top-left: car + camera ---
	_info_panel = _make_panel(_root)
	_info_panel.position = Vector2(24, 20)
	var info_box := VBoxContainer.new()
	info_box.add_theme_constant_override("separation", 2)
	_info_panel.add_child(info_box)
	_car_label = _make_label("", 20, COLOR_TEXT)
	info_box.add_child(_car_label)
	_cam_label = _make_label("", 14, COLOR_DIM)
	info_box.add_child(_cam_label)
	_gps_label = _make_label("", 14, COLOR_GOLD)
	_gps_label.visible = false
	info_box.add_child(_gps_label)

	# --- bottom-right: gauges (positioned by _layout) ---
	_gauge_panel = _make_panel(_root)
	_gauge_panel.position = Vector2(940, 542)
	var g_box := VBoxContainer.new()
	g_box.add_theme_constant_override("separation", 6)
	_gauge_panel.add_child(g_box)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 12)
	g_box.add_child(top_row)
	_speed_label = _make_label("000", 66, COLOR_TEXT)
	_speed_label.custom_minimum_size = Vector2(170, 0)
	_speed_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(_speed_label)
	var unit_col := VBoxContainer.new()
	unit_col.alignment = BoxContainer.ALIGNMENT_END
	top_row.add_child(unit_col)
	_unit_label = _make_label("KM/H", 14, COLOR_DIM)
	_unit_label.text = "MPH" if not bool(Settings.get_value(&"interface/units_metric", true)) else "KM/H"
	unit_col.add_child(_unit_label)
	_gear_label = _make_label("N", 40, COLOR_GOLD)
	_gear_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	unit_col.add_child(_gear_label)

	_rpm_back = _make_bar(g_box, 14, Color(0.14, 0.15, 0.18))
	_rpm_fill = _make_bar_fill(_rpm_back, COLOR_GOLD)
	_nitro_back = _make_bar(g_box, 10, Color(0.14, 0.15, 0.18))
	_nitro_fill = _make_bar_fill(_nitro_back, COLOR_NITRO)
	_nitro_label = _make_label("NITRO", 12, COLOR_DIM)
	g_box.add_child(_nitro_label)

	# --- bottom-left: adaptive input prompts ---
	_hint_panel = _make_panel(_root)
	_hint_panel.position = Vector2(24, 604)
	_hint_panel.size = Vector2(616, 92)
	var hint_box := VBoxContainer.new()
	hint_box.add_theme_constant_override("separation", 4)
	_hint_panel.add_child(hint_box)
	_hint_icons = HBoxContainer.new()
	_hint_icons.name = "PromptGlyphs"
	_hint_icons.add_theme_constant_override("separation", 6)
	_hint_icons.visible = false
	_hint_icons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint_box.add_child(_hint_icons)
	_hint_label = _make_label("", 14, COLOR_DIM)
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hint_box.add_child(_hint_label)

	# --- top-right: clickable minimap (opens Velocity OS -> Map) ---
	_minimap_panel = _make_panel(_root, 6)
	_minimap_panel.name = "MinimapPanel"
	_minimap_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_minimap = HudMinimap.new()
	_minimap.name = "Minimap"
	_minimap.custom_minimum_size = Vector2(176, 176)
	_minimap.size = Vector2(176, 176)
	_minimap.pressed.connect(_on_minimap_gui_pressed)
	_minimap_panel.add_child(_minimap)

	# --- centre: RESET TO ROAD (shown while broken_down; touch + controller "Select" + R) ---
	_reset_button = Button.new()
	_reset_button.name = "ResetToRoadButton"
	_reset_button.text = "RESET TO ROAD   (R / Select)"
	_reset_button.visible = false
	_reset_button.focus_mode = Control.FOCUS_ALL
	VelocityTheme.apply_button(_reset_button, 20)
	for st: String in ["normal", "hover", "pressed", "focus"]:
		_reset_button.add_theme_stylebox_override(st, VelocityTheme.flat(Color(0.16, 0.12, 0.09, 0.94), Color(COLOR_GOLD.r, COLOR_GOLD.g, COLOR_GOLD.b, 0.9), 12, 14, 2))
	_reset_button.add_theme_color_override("font_color", Color(1.0, 0.93, 0.80))
	_reset_button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.88))
	var reset_glyph := UIAssets.glyph(UIAssets.controller_family(), "reset_vehicle")
	if reset_glyph != null:
		_reset_button.icon = reset_glyph
		_reset_button.expand_icon = false
	_reset_button.pressed.connect(_on_reset_button_pressed)
	_root.add_child(_reset_button)

	# --- mobile touch controls (only shown when the platform reports touch) ---
	_touch_layer = Control.new()
	_touch_layer.name = "TouchControls"
	_touch_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_touch_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_touch_layer)
	var left_btn := _make_touch_button("◀", &"steer_left")
	left_btn.anchor_left = 0.04
	left_btn.anchor_top = 1.0
	left_btn.anchor_bottom = 1.0
	left_btn.offset_left = 0
	left_btn.offset_top = -250
	left_btn.offset_right = 120
	left_btn.offset_bottom = -130
	var right_btn := _make_touch_button("▶", &"steer_right")
	right_btn.anchor_left = 0.04
	right_btn.anchor_top = 1.0
	right_btn.anchor_bottom = 1.0
	right_btn.offset_left = 136
	right_btn.offset_top = -250
	right_btn.offset_right = 256
	right_btn.offset_bottom = -130
	var accel_btn := _make_touch_button("GAS", &"accelerate")
	accel_btn.anchor_left = 1.0
	accel_btn.anchor_top = 1.0
	accel_btn.anchor_right = 1.0
	accel_btn.anchor_bottom = 1.0
	accel_btn.offset_left = -136
	accel_btn.offset_top = -320
	accel_btn.offset_right = -16
	accel_btn.offset_bottom = -210
	var brake_btn := _make_touch_button("BRK", &"brake_reverse")
	brake_btn.anchor_left = 1.0
	brake_btn.anchor_top = 1.0
	brake_btn.anchor_right = 1.0
	brake_btn.anchor_bottom = 1.0
	brake_btn.offset_left = -256
	brake_btn.offset_top = -210
	brake_btn.offset_right = -140
	brake_btn.offset_bottom = -100
	var nitro_btn := _make_touch_button("NOS", &"nitro")
	nitro_btn.anchor_left = 1.0
	nitro_btn.anchor_top = 1.0
	nitro_btn.anchor_right = 1.0
	nitro_btn.anchor_bottom = 1.0
	nitro_btn.offset_left = -136
	nitro_btn.offset_top = -198
	nitro_btn.offset_right = -40
	nitro_btn.offset_bottom = -118
	var cam_btn := _make_touch_button("CAM", &"camera_toggle", true)
	cam_btn.anchor_left = 1.0
	cam_btn.anchor_top = 0.0
	cam_btn.anchor_right = 1.0
	cam_btn.anchor_bottom = 0.0
	cam_btn.offset_left = -104
	cam_btn.offset_top = 24
	cam_btn.offset_right = -24
	cam_btn.offset_bottom = 80
	var phone_btn := _make_touch_button("PHONE", &"phone_toggle", true)
	phone_btn.anchor_left = 1.0
	phone_btn.anchor_top = 0.0
	phone_btn.anchor_right = 1.0
	phone_btn.anchor_bottom = 0.0
	phone_btn.offset_left = -196
	phone_btn.offset_top = 24
	phone_btn.offset_right = -112
	phone_btn.offset_bottom = 80


func _on_minimap_gui_pressed() -> void:
	UISounds.play("navigate")
	minimap_pressed.emit()


func _on_reset_button_pressed() -> void:
	UISounds.play("confirm")
	reset_requested.emit()


func _make_panel(parent: Node, padding: int = 12) -> PanelContainer:
	var panel := PanelContainer.new()
	# Muted charcoal panel (Modern Glass UI texture when imported, flat fallback otherwise).
	panel.add_theme_stylebox_override("panel", VelocityTheme.panel(padding, 8, COLOR_PANEL))
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(panel)
	return panel


func _make_label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _make_bar(parent: Node, height: int, bg: Color) -> ColorRect:
	var back := ColorRect.new()
	back.color = bg
	back.custom_minimum_size = Vector2(0, height)
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(back)
	return back


func _make_bar_fill(back: ColorRect, color: Color) -> ColorRect:
	var fill := ColorRect.new()
	fill.color = color
	fill.position = Vector2.ZERO
	fill.size = Vector2(0, float(back.custom_minimum_size.y))
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.show_behind_parent = false
	back.add_child(fill)
	back.resized.connect(func() -> void: fill.size.y = back.size.y)
	return fill


func _make_touch_button(text: String, action: StringName, press_only: bool = false) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 16)
	button.add_theme_color_override("font_color", COLOR_TEXT)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.11, 0.13, 0.72)
	normal.border_color = COLOR_EDGE
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(10)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.22, 0.20, 0.16, 0.9)
	pressed.border_color = COLOR_GOLD
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("pressed", pressed)
	button.add_theme_stylebox_override("hover", normal)
	_touch_layer.add_child(button)
	_touch_buttons.append(button)
	if press_only:
		button.pressed.connect(func() -> void:
			Input.action_press(action)
			Input.action_release.call_deferred(action))
	else:
		button.button_down.connect(func() -> void: Input.action_press(action))
		button.button_up.connect(func() -> void: Input.action_release(action))
		button.mouse_exited.connect(func() -> void:
			if not Input.is_action_pressed(action):
				return
			Input.action_release(action))
	return button


## Controls -> Input mode: 0 Auto (platform), 1 Touch, 2 Keyboard, 3 Gamepad.
func _input_mode() -> int:
	return int(Settings.get_value(&"controls/input_mode", 0))


func _effective_touch() -> bool:
	var m := _input_mode()
	if m == 1:
		return true
	if m == 2 or m == 3:
		return false
	return PlatformCapabilities.can(&"touch_controls")


func _effective_gamepad() -> bool:
	var m := _input_mode()
	if m == 3:
		return true
	if m == 1 or m == 2:
		return false
	return PlatformCapabilities.can(&"gamepad") and Input.get_connected_joypads().size() > 0


func _refresh_platform_controls() -> void:
	var touch := _effective_touch()
	_touch_layer.visible = touch
	if _hint_icons != null:
		_hint_icons.visible = false
	if touch:
		_hint_label.text = "Touch: ◀ ▶ steer · GAS · BRK · NOS · CAM · PHONE · tap map"
		return
	if _effective_gamepad():
		var gparts := PackedStringArray()
		for entry: Array in [
			[&"steer_left", "steer"], [&"accelerate", "throttle"], [&"brake_reverse", "brake"],
			[&"handbrake", "handbrake"], [&"nitro", "nitro"], [&"camera_toggle", "camera"],
			[&"reset_vehicle", "reset"], [&"phone_toggle", "phone"],
		]:
			gparts.append("%s %s" % [_gamepad_glyph_text(entry[0]), entry[1]])
		_hint_label.text = "  ".join(gparts)
		return
	# Keyboard: Controller & Keyboard Icons glyphs when that pack is imported (shown as
	# small icons on the left of the prompt), otherwise key names read from the InputMap.
	_refresh_keyboard_glyphs()
	var parts := PackedStringArray()
	for entry: Array in [
		[&"accelerate", "Throttle"], [&"brake_reverse", "Brake / Reverse"], [&"steer_left", "Left"],
		[&"steer_right", "Right"], [&"handbrake", "Handbrake"], [&"nitro", "Nitro"],
		[&"camera_toggle", "Camera"], [&"free_look", "Hold free look"], [&"reset_vehicle", "Reset"],
		[&"phone_toggle", "Phone"],
	]:
		var key := _action_key_text(entry[0])
		if key != "":
			parts.append("%s %s" % [key, entry[1]])
	_hint_label.text = "   ".join(parts)


## Rebuilds the small keyboard glyph strip above the prompt text. Hidden entirely while
## the Controller & Keyboard Icons pack is missing (text-only fallback in _hint_label).
func _refresh_keyboard_glyphs() -> void:
	if _hint_icons == null:
		return
	for c: Node in _hint_icons.get_children():
		c.queue_free()
	var actions: Array[StringName] = [&"accelerate", &"brake_reverse", &"steer_left", &"steer_right", &"handbrake", &"nitro", &"camera_toggle", &"reset_vehicle", &"phone_toggle"]
	var shown := 0
	for a: StringName in actions:
		var tex := UIAssets.keyboard_glyph(a)
		if tex == null:
			continue
		var tr := TextureRect.new()
		tr.texture = tex
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.custom_minimum_size = Vector2(26, 26)
		tr.modulate = Color(1.0, 1.0, 1.0, 0.85)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hint_icons.add_child(tr)
		shown += 1
	_hint_icons.visible = shown > 0


## Short button name for controller prompts ("RT", "LT", "A", "X", "Y", "Start"…).
func _gamepad_glyph_text(action: StringName) -> String:
	match action:
		&"accelerate":
			return "RT"
		&"brake_reverse":
			return "LT"
		&"steer_left", &"steer_right":
			return "L-stick"
		&"handbrake":
			return "A"
		&"nitro":
			return "X"
		&"camera_toggle":
			return "Y"
		&"reset_vehicle":
			return "Select"
		&"phone_toggle":
			return "Start"
	return String(action).capitalize()


func _action_key_text(action: StringName) -> String:
	if not InputMap.has_action(action):
		return ""
	for ev: InputEvent in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var key := ev as InputEventKey
			return OS.get_keycode_string(key.physical_keycode if key.physical_keycode != 0 else key.keycode)
		if ev is InputEventJoypadButton:
			var jb := ev as InputEventJoypadButton
			return "Pad%d" % jb.button_index
	return ""


func _on_setting_changed(key: StringName, _value: Variant) -> void:
	if key == &"interface/hud_scale":
		_apply_scale()
	elif key == &"interface/show_hud":
		visible = bool(_value)
	elif key == &"interface/hud_opacity":
		_apply_opacity()
	elif key == &"interface/units_metric":
		if _unit_label != null:
			_unit_label.text = "KM/H" if bool(_value) else "MPH"
	elif key == &"controls/input_mode":
		_refresh_platform_controls()
		_layout()


func _apply_opacity() -> void:
	if _root != null:
		_root.modulate.a = clampf(float(Settings.get_value(&"interface/hud_opacity", 1.0)), 0.4, 1.0)


func _apply_scale() -> void:
	var scale_value := clampf(float(Settings.get_value(&"interface/hud_scale", 1.0)), 0.7, 1.5)
	_root.scale = Vector2(scale_value, scale_value)
	_apply_opacity()
	_layout()
	if bool(Settings.get_value(&"interface/show_hud", true)):
		visible = true


func _on_camera_mode_changed(_mode: int) -> void:
	pass


func _process(delta: float) -> void:
	if vehicle == null or not is_instance_valid(vehicle):
		return
	var kph := vehicle.get_speed_kph()
	var forward_kph := vehicle.get_forward_speed_kph()
	var metric := bool(Settings.get_value(&"interface/units_metric", true))
	_speed_label.text = "%03d" % int(round(kph if metric else kph * 0.621371))
	if _minimap != null and _minimap.visible:
		_minimap.set_player(vehicle.global_position, -vehicle.global_transform.basis.z)
	var gear := vehicle.get_gear()
	_gear_label.text = "R" if gear < 0 else str(gear)
	_car_label.text = vehicle.get_car_name()

	_refresh_timer -= delta
	if _refresh_timer <= 0.0:
		_refresh_timer = 0.25
		_cam_label.text = "Camera: %s" % (camera_rig.get_mode_name() if camera_rig != null else "—")
		if not _effective_touch():
			_refresh_platform_controls()

	var redline := maxf(1.0, vehicle.get_redline_rpm())
	var rpm_frac := clampf((vehicle.get_engine_rpm() - vehicle.get_idle_rpm() * 0.5) / redline, 0.0, 1.0)
	_set_fill(_rpm_fill, _rpm_back, rpm_frac)
	var hot := rpm_frac > 0.88
	_rpm_fill.color = COLOR_RED if hot else COLOR_GOLD
	_set_fill(_nitro_fill, _nitro_back, clampf(vehicle.get_nitro_fraction(), 0.0, 1.0))
	_nitro_label.text = "NITRO  %d%%%s" % [int(round(vehicle.get_nitro_fraction() * 100.0)), "  ▲ BOOST" if vehicle.is_boosting() else ""]
	_boost_flash.color.a = 0.06 if vehicle.is_boosting() else 0.0
	# Fade the prompt panel while reversing at speed is not needed; keep static.
	if forward_kph < -1.0:
		_gear_label.text = "R"


func _set_fill(fill: ColorRect, back: ColorRect, fraction: float) -> void:
	fill.size = Vector2(back.size.x * clampf(fraction, 0.0, 1.0), back.size.y)
	fill.position = Vector2.ZERO
