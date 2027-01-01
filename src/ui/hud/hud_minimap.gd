class_name HudMinimap
extends Control
## Clickable / tappable HUD minimap (top-right). Paints the six district pins, the road
## connector network, the active GPS route, the player arrow + heading and an
## "off route" hint in one lightweight Control (single _draw pass, no tiles, no shaders).
## A left click or a screen tap emits `pressed`; open_world opens Velocity OS straight
## on the World Map screen. Tapping the map with a mouse also triggers it, so the map
## works with touch, mouse and controller (controller opens the phone, then Map).

signal pressed

const BG := Color(0.055, 0.065, 0.085, 0.88)
const EDGE := Color(0.24, 0.25, 0.29, 0.95)
const ROAD := Color(0.33, 0.35, 0.39, 0.9)
const ROUTE := Color(0.839, 0.698, 0.431, 1.0)
const PIN := Color(0.62, 0.65, 0.70, 0.95)
const PIN_TARGET := Color(0.95, 0.78, 0.42, 1.0)
const PIN_HERE := Color(0.50, 0.72, 0.86, 1.0)
const PLAYER := Color(0.96, 0.96, 0.94, 1.0)
const TEXT := Color(0.80, 0.82, 0.86, 0.95)
const WARN := Color(0.86, 0.45, 0.36, 0.95)

var world_map: WorldMap
var _district_pos: Dictionary = {}      # id -> Vector2 (minimap px)
var _district_names: Dictionary = {}    # id -> short label
var _connector_px: Array = []           # Array[PackedVector2Array]
var _route_px: PackedVector2Array = PackedVector2Array()
var _min_x := 0.0
var _max_x := 0.0
var _min_z := 0.0
var _max_z := 0.0
var _has_bounds := false
var _player_px := Vector2.ZERO
var _player_valid := false
var _heading := Vector2(0.0, -1.0)
var _target_id := ""
var _here_id := ""
var _route_active := false
var _route_distance := 0.0
var _clicks := 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size = Vector2(176, 176)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = "Open World Map"


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			accept_event()
			_emit_pressed()
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			accept_event()
			_emit_pressed()


func _emit_pressed() -> void:
	_clicks += 1
	pressed.emit()


## Simulates a tap (used by the smoke test; same path as a real click/tap).
func simulate_press() -> void:
	_emit_pressed()


func get_click_count() -> int:
	return _clicks


func set_world_map(map: WorldMap) -> void:
	world_map = map
	_district_pos.clear()
	_district_names.clear()
	_connector_px.clear()
	_has_bounds = false
	if world_map == null:
		queue_redraw()
		return
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	for id: String in world_map.district_ids:
		var off := world_map.get_world_offset(id)
		min_x = minf(min_x, off.x)
		max_x = maxf(max_x, off.x)
		min_z = minf(min_z, off.z)
		max_z = maxf(max_z, off.z)
		var d := world_map.get_district(id)
		var nm := str(d.get("name", id))
		_district_names[id] = nm.get_slice(" ", 0).to_upper()
	for connector: Dictionary in world_map.get_connectors():
		for p: Variant in connector.get("points", []):
			var arr: Array = p
			var px := float(arr[0])
			var pz := float(arr[1])
			min_x = minf(min_x, px)
			max_x = maxf(max_x, px)
			min_z = minf(min_z, pz)
			max_z = maxf(max_z, pz)
	if min_x == INF:
		queue_redraw()
		return
	var pad := 360.0
	_min_x = min_x - pad
	_max_x = max_x + pad
	_min_z = min_z - pad
	_max_z = max_z + pad
	_has_bounds = true
	for connector: Dictionary in world_map.get_connectors():
		var pts := PackedVector2Array()
		for p: Variant in connector.get("points", []):
			var arr2: Array = p
			pts.append(_world_to_px(Vector2(float(arr2[0]), float(arr2[1]))))
		if pts.size() >= 2:
			_connector_px.append(pts)
	_layout_points()
	queue_redraw()


func _layout_points() -> void:
	_district_pos.clear()
	if world_map == null:
		return
	for id: String in world_map.district_ids:
		var off := world_map.get_world_offset(id)
		_district_pos[id] = _world_to_px(Vector2(off.x, off.z))


func _view_rect() -> Rect2:
	var w := maxf(size.x, 1.0)
	var h := maxf(size.y, 1.0)
	var inset := 8.0
	return Rect2(inset, inset, w - inset * 2.0, h - inset * 2.0)


func _world_to_px(p: Vector2) -> Vector2:
	if not _has_bounds:
		return Vector2.ZERO
	var r := _view_rect()
	var nx := (p.x - _min_x) / maxf(1.0, _max_x - _min_x)
	var nz := (p.y - _min_z) / maxf(1.0, _max_z - _min_z)
	return r.position + Vector2(nx * r.size.x, nz * r.size.y)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		if world_map != null and _has_bounds:
			# Rebuild connector polylines for the new size (cheap: a few hundred points).
			_connector_px.clear()
			for connector: Dictionary in world_map.get_connectors():
				var pts := PackedVector2Array()
				for p: Variant in connector.get("points", []):
					var arr: Array = p
					pts.append(_world_to_px(Vector2(float(arr[0]), float(arr[1]))))
				if pts.size() >= 2:
					_connector_px.append(pts)
			_layout_points()
		queue_redraw()


func set_gps_route(route: Dictionary, target_id: String, here_id: String, player_pos: Vector3, heading: Vector3) -> void:
	var active := bool(route.get("ok", false)) and not (route.get("points", PackedVector3Array()) as PackedVector3Array).is_empty()
	var new_route := PackedVector2Array()
	if active:
		if _has_bounds:
			for p: Vector3 in (route.get("points", PackedVector3Array()) as PackedVector3Array):
				new_route.append(_world_to_px(Vector2(p.x, p.z)))
		_route_distance = float(route.get("distance_m", 0.0))
	_player_px = _world_to_px(Vector2(player_pos.x, player_pos.z)) if _has_bounds else Vector2.ZERO
	_player_valid = _has_bounds
	var h := Vector2(heading.x, heading.z)
	if h.length_squared() > 0.0001:
		_heading = h.normalized()
	var changed := active != _route_active or target_id != _target_id or here_id != _here_id or new_route != _route_px
	_route_active = active
	_target_id = target_id if active else ""
	_here_id = here_id
	_route_px = new_route
	if changed:
		queue_redraw()


## Updates just the player arrow (called every frame by the HUD; cheap redraw).
func set_player(player_pos: Vector3, heading: Vector3) -> void:
	if not _has_bounds:
		return
	_player_px = _world_to_px(Vector2(player_pos.x, player_pos.z))
	_player_valid = true
	var h := Vector2(heading.x, heading.z)
	if h.length_squared() > 0.0001:
		_heading = h.normalized()
	queue_redraw()


func is_route_active() -> bool:
	return _route_active


func get_target_id() -> String:
	return _target_id


func _draw() -> void:
	var full := Rect2(Vector2.ZERO, size)
	draw_rect(full, BG, true)
	# subtle grid
	var r := _view_rect()
	var grid := Color(0.24, 0.25, 0.29, 0.25)
	for i: int in range(1, 4):
		var gx := r.position.x + r.size.x * float(i) / 4.0
		draw_line(Vector2(gx, r.position.y), Vector2(gx, r.end.y), grid, 1.0)
		var gy := r.position.y + r.size.y * float(i) / 4.0
		draw_line(Vector2(r.position.x, gy), Vector2(r.end.x, gy), grid, 1.0)
	draw_rect(full, EDGE, false, 1.0)

	if not _has_bounds:
		return
	for pts: PackedVector2Array in _connector_px:
		draw_polyline(pts, ROAD, 1.4, true)
	if _route_active and _route_px.size() >= 2:
		draw_polyline(_route_px, ROUTE, 2.6, true)

	var font := ThemeDB.fallback_font
	for id: String in _district_pos:
		var p: Vector2 = _district_pos[id]
		var col := PIN
		if id == _here_id:
			col = PIN_HERE
		if id == _target_id:
			col = PIN_TARGET
		var radius := 4.2 if id == _target_id else 3.2
		draw_circle(p, radius + 1.6, Color(0.04, 0.05, 0.07, 0.95))
		draw_circle(p, radius, col)
		if id == _here_id and id != _target_id:
			draw_arc(p, 7.0, 0.0, TAU, 20, PIN_HERE, 1.4, true)
		if id == _target_id:
			draw_arc(p, 8.0, 0.0, TAU, 24, Color(PIN_TARGET.r, PIN_TARGET.g, PIN_TARGET.b, 0.6), 1.6, true)
		if font != null and _district_names.has(id):
			var label := str(_district_names[id])
			var tsize := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 9)
			var lp := Vector2(clampf(p.x - tsize.x * 0.5, 2.0, maxf(2.0, size.x - tsize.x - 2.0)), clampf(p.y + 14.0, 12.0, size.y - 2.0))
			draw_string(font, lp + Vector2(1, 1), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0, 0, 0, 0.75))
			draw_string(font, lp, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, TEXT)

	if _player_valid:
		# Arrow points along the car's heading (world -Z = north = up on the map).
		var fwd := _heading
		var right := Vector2(-fwd.y, fwd.x)
		var tip := _player_px + fwd * 9.0
		var back_l := _player_px - fwd * 6.0 + right * 5.5
		var back_r := _player_px - fwd * 6.0 - right * 5.5
		draw_colored_polygon(PackedVector2Array([tip + fwd * 1.5, back_l - fwd * 1.5, back_r - fwd * 1.5]), Color(0.03, 0.04, 0.05, 0.9))
		draw_colored_polygon(PackedVector2Array([tip, back_l, back_r]), PLAYER)

	# Header / off-route hint
	if font != null:
		var header := "GPS %s" % ("ON" if _route_active else "OFF")
		draw_string(font, Vector2(8, 15), header, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, ROUTE if _route_active else TEXT)
		if _route_active and _route_distance > 0.0:
			var dist := "%d m" % int(round(_route_distance))
			var ds := font.get_string_size(dist, HORIZONTAL_ALIGNMENT_LEFT, -1, 10)
			draw_string(font, Vector2(size.x - ds.x - 8.0, 15), dist, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, TEXT)
