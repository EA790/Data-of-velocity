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

var vehicle: BaseVehicle
var camera_rig: VelocityCameraRig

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


## Viewport-space rectangles of every HUD element for bounds checks.
func get_screen_bounds() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for c: Control in [_info_panel, _gauge_panel, _hint_panel]:
		if c == null or not is_instance_valid(c) or not c.is_visible_in_tree():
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
	unit_col.add_child(_make_label("KM/H", 14, COLOR_DIM))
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
	_hint_label = _make_label("", 14, COLOR_DIM)
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_hint_panel.add_child(_hint_label)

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


func _make_panel(parent: Node, padding: int = 12) -> PanelContainer:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_PANEL
	style.border_color = COLOR_EDGE
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(padding)
	panel.add_theme_stylebox_override("panel", style)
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


func _refresh_platform_controls() -> void:
	var touch := PlatformCapabilities.can(&"touch_controls")
	_touch_layer.visible = touch
	if touch:
		_hint_label.text = "Touch: ◀ ▶ steer · GAS · BRK · NOS · CAM · PHONE"
		return
	if PlatformCapabilities.can(&"gamepad") and Input.get_connected_joypads().size() > 0:
		_hint_label.text = "Left stick steer · RT throttle · LT brake · A handbrake · X nitro · Y camera · LB free look · Start phone"
		return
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


func _apply_scale() -> void:
	var scale_value := clampf(float(Settings.get_value(&"interface/hud_scale", 1.0)), 0.7, 1.5)
	_root.scale = Vector2(scale_value, scale_value)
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
	_speed_label.text = "%03d" % int(round(kph))
	var gear := vehicle.get_gear()
	_gear_label.text = "R" if gear < 0 else str(gear)
	_car_label.text = vehicle.get_car_name()

	_refresh_timer -= delta
	if _refresh_timer <= 0.0:
		_refresh_timer = 0.25
		_cam_label.text = "Camera: %s" % (camera_rig.get_mode_name() if camera_rig != null else "—")
		if not PlatformCapabilities.can(&"touch_controls"):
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
