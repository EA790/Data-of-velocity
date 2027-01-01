class_name VelocityOS
extends CanvasLayer
## Velocity OS — the in-game phone overlay (layer 20).
##
## Lockscreen (real system clock) -> app grid -> app pages. Opening the phone pauses the
## world in offline sessions and does NOT pause during an online session. Every page reads
## real data: data/races/race_types.json, data/blacklist/blacklist_15.json,
## data/store/catalog.json, data/credits.json, data/cars/*, SaveSystem, NetworkManager,
## StoreService (cash-only Shop / Dealer), GraphicsConfig and Settings.

signal phone_opened()
signal phone_closed()
## Emitted by the Map app "Fast Travel" buttons; open_world moves the car there.
signal fast_travel_requested(district_id: String)

const GOLD := Color("#D6B26E")
const BG := Color(0.055, 0.06, 0.07, 0.96)
const CARD := Color(0.11, 0.115, 0.13, 0.95)
const TEXT := Color(0.92, 0.92, 0.90)
const MUTED := Color(0.62, 0.64, 0.66)
const APPS: Array = [
	["races", "Races"], ["messages", "Messages"], ["invites", "Invites"], ["blacklist", "Blacklist"],
	["map", "Map"], ["garage", "Garage"], ["shop", "Shop"], ["dealer", "Dealer"], ["camera", "Camera"],
	["settings", "Settings"], ["save", "Save"], ["radio", "Radio"], ["menu", "Menu"],
]

var is_open: bool = false
var unlocked: bool = false
var current_app: String = ""
var _paused_by_phone: bool = false
var _tween: Tween
var _panel: PanelContainer
var _body: VBoxContainer
var _clock: Label
var _date: Label
var _screens: MarginContainer  # holds lockscreen or home/app content

var _vehicle_provider: Callable
var _camera_rig: VelocityCameraRig
var _credits_cache: Array = []
var _toast: Label
var _root: Control
var _world_map: WorldMap
var _gps_target_id: String = ""
var _gps_route: Dictionary = {}


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	visible = false
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_on_viewport_resized):
		vp.size_changed.connect(_on_viewport_resized)


func bind(vehicle_provider: Callable, camera_rig: VelocityCameraRig) -> void:
	_vehicle_provider = vehicle_provider
	_camera_rig = camera_rig


## Binds the open-world map so Map/GPS lists the real districts and routes between them.
func set_world_map(map: WorldMap) -> void:
	_world_map = map
	_gps_target_id = ""
	_gps_route = {}


## UI root Control (the whole phone screen). PhonePresenter reparents it into a SubViewport
## when a 3D phone model is imported; in 2D overlay mode it stays on this CanvasLayer.
func get_ui_root() -> Control:
	return _root


## Opens the phone unlocked directly on `app_id` (e.g. "map" from the HUD minimap tap).
func open_to_app(app_id: String) -> void:
	if not is_open:
		open_phone()
	unlocked = true
	current_app = app_id
	_refresh()


## Sets the GPS destination and rebuilds the current screen (returns false for unknown ids).
func set_gps_target(district_id: String) -> bool:
	if _world_map == null or _world_map.get_district(district_id).is_empty():
		return false
	_gps_target_id = district_id
	if district_id != "":
		UISounds.play("gps_set")
	if visible:
		_refresh()
	return true


## Clears the GPS destination / route.
func clear_gps_target() -> void:
	_gps_target_id = ""
	_gps_route = {}
	UISounds.play("gps_clear")
	if visible:
		_refresh()


## District id currently targeted by the GPS ("" when no destination is set).
func get_gps_target_id() -> String:
	return _gps_target_id


## Last computed route from WorldMap.find_route() ({} when no route is active).
func get_gps_route() -> Dictionary:
	return _gps_route


func _on_viewport_resized() -> void:
	_layout_phone()


## Sizes and places the phone fully inside the viewport (safe-area aware on mobile).
## `forced_size` lets tests lay out against another resolution.
func _layout_phone(forced_size := Vector2.ZERO) -> void:
	var vp := get_viewport()
	var size := forced_size
	if size.x <= 0.0 or size.y <= 0.0:
		size = vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	var safe := _safe_margins()
	var avail_w := maxf(120.0, size.x - safe.x - safe.z)
	var avail_h := maxf(120.0, size.y - safe.y - safe.w)
	var h := minf(660.0, avail_h)
	var w := minf(380.0, avail_w)
	if h < 660.0:
		# Small landscape screens: keep a phone-like portrait shape that still fits.
		w = minf(w, maxf(240.0, h * 0.62))
	w = minf(w, avail_w)
	_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_panel.position = Vector2(size.x - safe.z - w, safe.y + (avail_h - h) * 0.5)
	_panel.size = Vector2(w, h)


## Viewport-space rectangles of the phone panel and toast (for bounds checks).
func get_screen_bounds() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for c: Control in [_panel, _toast]:
		if c == null or not is_instance_valid(c) or not c.visible:
			continue
		var gt := c.get_global_transform()
		var sc := gt.get_scale()
		out.append(Rect2(gt.origin, c.size * Vector2(absf(sc.x), absf(sc.y))))
	return out


## Safe-area margins in viewport pixels: Vector4(left, top, right, bottom).
func _safe_margins() -> Vector4:
	var m := Vector4(12.0, 12.0, 12.0, 12.0)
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
	m.y = maxf(12.0, float(safe.position.y) * sy)
	m.z = maxf(12.0, float(screen.x - safe.end.x) * sx)
	m.w = maxf(12.0, float(screen.y - safe.end.y) * sy)
	return m


func _build() -> void:
	var root := Control.new()
	root.name = "PhoneRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_root = root
	_panel = PanelContainer.new()
	_panel.name = "Phone"
	_panel.custom_minimum_size = Vector2(200, 200)
	_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG
	sb.set_corner_radius_all(28)
	sb.set_border_width_all(2)
	sb.border_color = Color(GOLD.r, GOLD.g, GOLD.b, 0.35)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 16
	sb.content_margin_bottom = 16
	_panel.add_theme_stylebox_override("panel", sb)
	root.add_child(_panel)
	_screens = MarginContainer.new()
	_panel.add_child(_screens)
	_toast = Label.new()
	_toast.name = "Toast"
	_toast.visible = false
	_toast.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_toast.offset_top = -64
	_toast.offset_bottom = -28
	_toast.offset_left = -180
	_toast.offset_right = 180
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_font_size_override("font_size", 13)
	_toast.add_theme_color_override("font_color", GOLD)
	root.add_child(_toast)
	_layout_phone()


# ------------------------------------------------------------------ open / close

func open_phone() -> void:
	if is_open:
		return
	is_open = true
	unlocked = false
	current_app = ""
	visible = true
	UISounds.play("phone_open")
	if not NetworkManager.is_online_session():
		get_tree().paused = true
		_paused_by_phone = true
		UISounds.play("pause")
	_layout_phone()
	_refresh()
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_panel.modulate.a = 0.0
	_tween = create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_panel, "modulate:a", 1.0, 0.22)
	phone_opened.emit()


func close_phone() -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	UISounds.play("phone_close")
	if _paused_by_phone:
		get_tree().paused = false
		_paused_by_phone = false
		UISounds.play("unpause")
	phone_closed.emit()


func toggle_phone() -> void:
	if is_open:
		close_phone()
	else:
		open_phone()


func _input(event: InputEvent) -> void:
	if not is_open:
		return
	if event.is_action_pressed("phone_toggle") or (event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode == KEY_ESCAPE):
		if current_app != "" or unlocked:
			_go_home()
		else:
			close_phone()
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if not visible:
		return
	var now := Time.get_datetime_dict_from_system()
	var hh := "%02d" % int(now.get("hour", 0))
	var mm := "%02d" % int(now.get("minute", 0))
	if _clock != null and is_instance_valid(_clock):
		_clock.text = hh + ":" + mm
		if _date != null and is_instance_valid(_date):
			_date.text = "%04d-%02d-%02d" % [int(now.get("year", 0)), int(now.get("month", 0)), int(now.get("day", 0))]


# ------------------------------------------------------------------ screens

func _clear_body() -> void:
	for c: Node in _screens.get_children():
		_screens.remove_child(c)
		c.queue_free()
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 8)
	_screens.add_child(_body)


func _refresh() -> void:
	if not is_open:
		return
	if not unlocked:
		_build_lockscreen()
	elif current_app == "":
		_build_home()
	else:
		_build_app(current_app)


func _build_lockscreen() -> void:
	_clear_body()
	var top := Control.new()
	top.custom_minimum_size = Vector2(0, 120)
	_body.add_child(top)
	_clock = _label("00:00", 64, TEXT)
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.add_child(_clock)
	_date = _label("", 16, MUTED)
	_date.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.add_child(_date)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(spacer)
	_body.add_child(_label("Velocity OS", 20, GOLD))
	_body.add_child(_label("Offline · %s" % PlatformCapabilities.device_name(), 13, MUTED))
	var unlock_btn := _button("Unlock", _on_unlock)
	_body.add_child(unlock_btn)


func _on_unlock() -> void:
	unlocked = true
	current_app = ""
	_refresh()


func _go_home() -> void:
	UISounds.play("back")
	current_app = ""
	_refresh()


func _build_home() -> void:
	_clear_body()
	var head := HBoxContainer.new()
	head.add_child(_label("Velocity OS", 20, GOLD))
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sp)
	head.add_child(_label(str(NetworkManager.get_mode_name()), 12, MUTED))
	_body.add_child(head)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for app: Array in APPS:
		var app_id := str(app[0])
		var b := _button(str(app[1]), _on_app_pressed.bind(app_id))
		b.custom_minimum_size = Vector2(100, 64)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		# App icon from the icon packs when imported; monogram text stays as the fallback.
		var icon_tex := UIAssets.app_icon(app_id)
		if icon_tex != null:
			b.icon = icon_tex
			b.add_theme_constant_override("icon_max_width", 26)
			b.expand_icon = false
		grid.add_child(b)
	_body.add_child(grid)
	var sp2 := Control.new()
	sp2.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(sp2)
	var dock := HBoxContainer.new()
	dock.add_child(_button("Lock", _on_lock))
	var sp3 := Control.new()
	sp3.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.add_child(sp3)
	dock.add_child(_button("Close", close_phone))
	_body.add_child(dock)


func _on_lock() -> void:
	unlocked = false
	current_app = ""
	_refresh()


func _on_app_pressed(app_id: String) -> void:
	UISounds.play("tab")
	current_app = app_id
	if app_id == "camera" and _camera_rig != null:
		_camera_rig.toggle_mode()
	_refresh()


func _build_app(app_id: String) -> void:
	_clear_body()
	var head := HBoxContainer.new()
	head.add_child(_button("‹ Back", _go_home))
	var title := _label(_app_title(app_id), 18, GOLD)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(title)
	_body.add_child(head)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	scroll.add_child(list)
	match app_id:
		"races": _app_races(list)
		"messages": _app_messages(list)
		"invites": _app_invites(list)
		"blacklist": _app_blacklist(list)
		"map": _app_map(list)
		"garage": _app_garage(list)
		"shop": _app_catalog(list, "shop")
		"dealer": _app_catalog(list, "dealer")
		"camera": _app_camera(list)
		"settings": _app_settings(list)
		"credits": _app_credits(list)
		"save": _app_save(list)
		"radio": _app_radio(list)
		"menu": _app_menu(list)
		_: list.add_child(_label("Unknown app.", 14, MUTED))


func _app_title(app_id: String) -> String:
	for app: Array in APPS:
		if str(app[0]) == app_id:
			return str(app[1])
	return app_id.capitalize()


# ------------------------------------------------------------------ apps

func _app_races(list: VBoxContainer) -> void:
	var parsed: Variant = _read_json("res://data/races/race_types.json")
	if typeof(parsed) != TYPE_DICTIONARY:
		list.add_child(_label("Race data unavailable.", 14, MUTED))
		return
	for rt: Dictionary in parsed.get("race_types", []):
		list.add_child(_card(str(rt.get("name", "Race")), "%s\nRivals: %s" % [str(rt.get("description", "")), str(rt.get("opponents", "?"))]))
	for a: Dictionary in parsed.get("free_roam_activities", []):
		list.add_child(_card(str(a.get("name", "Activity")), str(a.get("description", ""))))


func _app_messages(list: VBoxContainer) -> void:
	var lb: Variant = _read_json("res://data/blacklist/blacklist_15.json")
	var profile: Dictionary = SaveSystem.profile
	var next_line := "Blacklist ladder complete."
	if typeof(lb) == TYPE_DICTIONARY:
		var entries: Array = lb.get("entries", [])
		entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("rank", 99)) < int(b.get("rank", 99)))
		for e: Dictionary in entries:
			if not SaveSystem.is_blacklist_defeated(int(e.get("rank", 0))):
				next_line = "Next rival: %s \"%s\" (rank %d) — %d wins, %s credit bounty." % [str(e.get("name", "?")), str(e.get("alias", "?")), int(e.get("rank", 0)), int(e.get("wins_required", 0)), _format_credits(int(e.get("bounty_required", 0)))]
				break
	list.add_child(_card("Race director", next_line))
	list.add_child(_card("Bank", "Balance: %s credits" % _format_credits(int(profile.get("cash", 0)))))
	var stats: Dictionary = profile.get("stats", {})
	list.add_child(_card("Season recap", "Races won: %d · Distance: %.1f km · Top speed: %.0f km/h" % [int(stats.get("races_won", 0)), float(stats.get("distance_km", 0.0)), float(stats.get("top_speed_kph", 0.0))]))


func _app_invites(list: VBoxContainer) -> void:
	list.add_child(_card("Network", "Mode: %s\nPeers: %d\nLAN address: %s" % [NetworkManager.get_mode_name(), NetworkManager.get_peer_ids().size(), NetworkManager.get_lan_address()]))
	if PlatformCapabilities.can(&"lan"):
		var host := _button("Host LAN session", func() -> void:
			var err := NetworkManager.host_lan()
			_refresh())
		list.add_child(host)
	else:
		list.add_child(_label("LAN play is not available on this platform.", 13, MUTED))
	if NetworkManager.get_mode_name() != "Offline":
		list.add_child(_button("Leave session", func() -> void:
			NetworkManager.leave()
			_refresh()))
	var online_note := "Online play is not configured in this build." if not NetworkManager.ONLINE_ENDPOINT_CONFIGURED else "Online endpoint configured."
	list.add_child(_label(online_note, 12, MUTED))


func _app_blacklist(list: VBoxContainer) -> void:
	var lb: Variant = _read_json("res://data/blacklist/blacklist_15.json")
	if typeof(lb) != TYPE_DICTIONARY:
		list.add_child(_label("Blacklist data unavailable.", 14, MUTED))
		return
	var entries: Array = lb.get("entries", [])
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("rank", 99)) < int(b.get("rank", 99)))
	for e: Dictionary in entries:
		var rank := int(e.get("rank", 0))
		var defeated: bool = SaveSystem.is_blacklist_defeated(rank)
		list.add_child(_card("#%d %s \"%s\"" % [rank, str(e.get("name", "?")), str(e.get("alias", "?"))], "%s · Win: %s" % [str(e.get("bio", "")), "DEFEATED" if defeated else "%d wins / %s credits" % [int(e.get("wins_required", 0)), _format_credits(int(e.get("bounty_required", 0)))]]))


func _app_map(list: VBoxContainer) -> void:
	if _world_map == null:
		list.add_child(_label("World map data is not loaded.", 14, MUTED))
		return
	var pos := Vector3.ZERO
	var speed := 0.0
	var has_vehicle := false
	if _vehicle_provider.is_valid():
		var v: Variant = _vehicle_provider.call()
		if v != null and is_instance_valid(v):
			var veh := v as BaseVehicle
			pos = veh.global_position
			speed = veh.get_speed_kph()
			has_vehicle = true
	var here := _world_map.nearest_district(pos) if has_vehicle else str(_world_map.get_district_ids()[0])
	if _world_map.get_district(_gps_target_id).is_empty():
		_gps_target_id = here
	if _gps_target_id == here:
		_gps_route = {}
	list.add_child(_card("Seahill Cities — %d districts" % _world_map.get_district_ids().size(),
		"Current district: %s\nYou: X %.0f m · Z %.0f m · %.0f km/h" % [str(_world_map.get_district(here).get("name", here)), pos.x, pos.z, speed]))
	if _gps_target_id != here:
		var route := _world_map.find_route(here, _gps_target_id)
		if bool(route.get("ok", false)):
			_gps_route = route
			var mins := maxi(1, int(round(float(route.get("eta_s", 0.0)) / 60.0)))
			var via: Array = route.get("via", [])
			list.add_child(_card("GPS → %s" % str(_world_map.get_district(_gps_target_id).get("name", _gps_target_id)),
				"%.1f km · about %d min\nRoute: %s" % [float(route.get("distance_m", 0.0)) / 1000.0, mins, _district_names(via)]))
			list.add_child(_button("Clear route", func() -> void:
				_gps_target_id = here
				_gps_route = {}
				UISounds.play("gps_clear")
				_refresh()))
		else:
			_gps_route = {}
			list.add_child(_label("No road route to %s." % str(_world_map.get_district(_gps_target_id).get("name", _gps_target_id)), 13, MUTED))
	else:
		list.add_child(_card("GPS", "You are in %s. Pick a destination below to route over the road network." % str(_world_map.get_district(here).get("name", here))))
	for id: String in _world_map.get_district_ids():
		var d: Dictionary = _world_map.get_district(id)
		var mood: Dictionary = d.get("mood", {})
		var off := _world_map.get_world_offset(id)
		var dist_km := Vector2(off.x - pos.x, off.z - pos.z).length() / 1000.0
		var tag := " · DESTINATION" if id == _gps_target_id else (" · HERE" if id == here else "")
		var mood_text := str(mood.get("sky_preset", "")).replace("_", " ")
		var tod := str(mood.get("time_of_day", ""))
		list.add_child(_card("%s%s" % [str(d.get("name", id)), tag],
			"%s · %s%s · %.1f km away" % [str(d.get("region", "")), mood_text, (" · " + tod) if tod != "" else "", dist_km]))
		if id != here and id != _gps_target_id:
			var target := id
			list.add_child(_button("Set GPS: %s" % str(d.get("name", id)), func() -> void:
				_gps_target_id = target
				_gps_route = {}
				UISounds.play("gps_set")
				_refresh()))
		if id != here:
			var ft_target := id
			var ft_name := str(d.get("name", id))
			list.add_child(_button("Fast Travel: %s" % ft_name, func() -> void:
				UISounds.play("confirm")
				fast_travel_requested.emit(ft_target)
				close_phone()))
	var slots: Array = _world_map.get_future_slots()
	if not slots.is_empty():
		var names := PackedStringArray()
		for slot: Variant in slots:
			if typeof(slot) == TYPE_DICTIONARY:
				names.append(str((slot as Dictionary).get("name", (slot as Dictionary).get("id", "?"))))
		list.add_child(_label("Planned towns/camps (config-only slots): %s" % ", ".join(names), 11, MUTED))
	var attr: Dictionary = _world_map.get_attribution()
	if not attr.is_empty():
		list.add_child(_label("%s · %s · credit: %s" % [str(attr.get("source", "")), str(attr.get("licence", "")), str(attr.get("credit", ""))], 11, MUTED))


func _district_names(ids: Array) -> String:
	var names := PackedStringArray()
	for id_v: Variant in ids:
		var id := str(id_v)
		names.append(str(_world_map.get_district(id).get("name", id)) if _world_map != null else id)
	return " → ".join(names)


func _app_garage(list: VBoxContainer) -> void:
	var active := SaveSystem.get_active_car()
	for car: Dictionary in _load_cars():
		if not bool(car.get("model", {}).get("available", false)):
			continue
		var cid := str(car.get("id", ""))
		var owned: bool = SaveSystem.owns_car(cid)
		var status := ("ACTIVE" if cid == active else ("Owned" if owned else "Locked · %s credits" % _format_credits(int(car.get("price", 0)))))
		list.add_child(_card("%s — %s" % [str(car.get("name", cid)), str(car.get("car_class", ""))], "%s · %s · %s" % [str(car.get("drivetrain", "")), status, str(car.get("model", {}).get("glb_path", ""))]))
		if owned and cid != active:
			list.add_child(_button("Set active: " + str(car.get("name", cid)), func() -> void:
				SaveSystem.set_active_car(cid)
				_refresh()))


func _app_catalog(list: VBoxContainer, app: String) -> void:
	# Cash-only shop: every price is in earned credits. No real-money fields exist.
	var items: Array = StoreService.get_catalog_for(app)
	if items.is_empty():
		list.add_child(_label("Nothing in stock yet.", 14, MUTED))
	list.add_child(_label("Balance: %s credits (earned in-game)" % _format_credits(int(SaveSystem.get_cash())), 12, MUTED))
	if app == "dealer":
		list.add_child(_label("Car and event packs. Bought with credits only — Velocity has no real-money purchases.", 11, MUTED))
	for item: Dictionary in items:
		var iid := str(item.get("id", ""))
		var owned: bool = StoreService.owns(iid)
		var price := int(item.get("price_cash", 0))
		var status := "Owned" if owned else ("%s credits" % _format_credits(price))
		var kind_label := str(item.get("kind", "")).replace("_", " ").capitalize()
		list.add_child(_card("%s — %s" % [str(item.get("name", iid)), kind_label], "%s\n%s" % [str(item.get("description", "")), status]))
		if not owned:
			list.add_child(_button("Buy for %s credits" % _format_credits(price), func() -> void:
				var ok: bool = StoreService.purchase(iid)
				UISounds.play("purchase" if ok else "error")
				_refresh()
				if not ok:
					_notify("%s: not enough credits yet." % str(item.get("name", iid)))))


func _app_camera(list: VBoxContainer) -> void:
	var mode_name := _camera_rig.get_mode_name() if _camera_rig != null else "n/a"
	list.add_child(_card("Camera", "Current view: %s" % mode_name))
	list.add_child(_button("Switch view", func() -> void:
		if _camera_rig != null:
			_camera_rig.toggle_mode()
		_refresh()))


const RESOLUTION_SCALES: Array[float] = [0.5, 0.75, 0.9, 1.0]
const FPS_LIMITS: Array[int] = [30, 60, 90, 120, 144, 0]
const INPUT_MODE_LABELS: Array[String] = ["Auto", "Touch", "Keyboard", "Gamepad"]


## Every control writes straight to Settings, which applies the change live (audio buses,
## Engine.max_fps, vsync, root scaling_3d_scale, sun shadows, environment fog, HUD, camera
## FOV/mode, steering, units, FpsMonitor) and persists it to user://settings.cfg.
func _app_settings(list: VBoxContainer) -> void:
	# --- Graphics ---
	list.add_child(_card("Graphics", "Preset: %s · resolution scale %d%% · shadows %s · fog %s\nFPS cap: %s · V-Sync: %s" % [
		GraphicsConfig.get_tier_label(),
		int(round(float(Settings.get_value(&"graphics/resolution_scale", 1.0)) * 100.0)),
		"on" if bool(Settings.get_value(&"graphics/shadows", true)) else "off",
		"on" if bool(Settings.get_value(&"graphics/fog", true)) else "off",
		("uncapped" if int(Settings.get_value(&"graphics/fps_limit", 60)) == 0 else str(int(Settings.get_value(&"graphics/fps_limit", 60)))),
		"on" if bool(Settings.get_value(&"graphics/vsync", true)) else "off"]))
	list.add_child(_button("Graphics preset: %s" % GraphicsConfig.get_tier_label(), func() -> void:
		var order: Array = GraphicsConfig.TIER_ORDER
		var idx := maxi(0, order.find(GraphicsConfig.get_tier()))
		GraphicsConfig.set_tier(order[(idx + 1) % order.size()])
		_refresh()))
	list.add_child(_button("Resolution scale: %d%%" % int(round(float(Settings.get_value(&"graphics/resolution_scale", 1.0)) * 100.0)), func() -> void:
		var cur := float(Settings.get_value(&"graphics/resolution_scale", 1.0))
		var pick := RESOLUTION_SCALES[0]
		for s: float in RESOLUTION_SCALES:
			if s > cur + 0.001:
				pick = s
				break
		Settings.set_value(&"graphics/resolution_scale", pick)
		_refresh()))
	list.add_child(_button("Shadows: %s" % ("on" if bool(Settings.get_value(&"graphics/shadows", true)) else "off"), func() -> void:
		Settings.set_value(&"graphics/shadows", not bool(Settings.get_value(&"graphics/shadows", true)))
		_refresh()))
	list.add_child(_button("Fog: %s" % ("on" if bool(Settings.get_value(&"graphics/fog", true)) else "off"), func() -> void:
		Settings.set_value(&"graphics/fog", not bool(Settings.get_value(&"graphics/fog", true)))
		_refresh()))
	list.add_child(_button("FPS cap: %s" % ("uncapped" if int(Settings.get_value(&"graphics/fps_limit", 60)) == 0 else str(int(Settings.get_value(&"graphics/fps_limit", 60)))), func() -> void:
		var cur := int(Settings.get_value(&"graphics/fps_limit", 60))
		var idx := FPS_LIMITS.find(cur)
		Settings.set_value(&"graphics/fps_limit", FPS_LIMITS[(idx + 1) % FPS_LIMITS.size()])
		_refresh()))
	list.add_child(_button("V-Sync: %s" % ("on" if bool(Settings.get_value(&"graphics/vsync", true)) else "off"), func() -> void:
		Settings.set_value(&"graphics/vsync", not bool(Settings.get_value(&"graphics/vsync", true)))
		_refresh()))
	list.add_child(_button("FPS monitor: %s" % Settings.fps_monitor_label(Settings.get_fps_monitor_mode()), func() -> void:
		Settings.set_fps_monitor_mode((Settings.get_fps_monitor_mode() + 1) % 4)
		Settings.set_value(&"interface/fps_monitor_enabled", Settings.get_fps_monitor_mode() > 0)
		_refresh()))

	# --- Audio (live on the Master / Music / SFX / UI / Engine buses) ---
	list.add_child(_card("Audio", "Master %d%% · Music %d%% · SFX %d%% · UI %d%%" % [
		_audio_percent(&"audio/master", 0.85), _audio_percent(&"audio/music", 0.7),
		_audio_percent(&"audio/sfx", 0.85), _audio_percent(&"audio/ui", 0.8)]))
	_slider_row(list, "Master volume", &"audio/master", 0.0, 1.0, 0.01, "%d%%", 100.0)
	_slider_row(list, "Music volume", &"audio/music", 0.0, 1.0, 0.01)
	_slider_row(list, "SFX volume", &"audio/sfx", 0.0, 1.0, 0.01)
	_slider_row(list, "UI volume", &"audio/ui", 0.0, 1.0, 0.01)

	# --- Controls ---
	list.add_child(_card("Controls", "Input mode: %s · steering sensitivity %d%%" % [
		INPUT_MODE_LABELS[clampi(int(Settings.get_value(&"controls/input_mode", 0)), 0, 3)],
		int(round(float(Settings.get_value(&"controls/steer_sensitivity", 1.0)) * 100.0))]))
	list.add_child(_button("Input mode: %s" % INPUT_MODE_LABELS[clampi(int(Settings.get_value(&"controls/input_mode", 0)), 0, 3)], func() -> void:
		Settings.set_value(&"controls/input_mode", (clampi(int(Settings.get_value(&"controls/input_mode", 0)), 0, 3) + 1) % 4)
		_refresh()))
	_slider_row(list, "Steering sensitivity", &"controls/steer_sensitivity", 0.3, 2.0, 0.05)

	# --- Camera ---
	list.add_child(_card("Camera", "Mode: %s · FOV offset %+d°" % [
		"Chase" if int(Settings.get_value(&"camera/mode", 0)) == 0 else "Cockpit",
		int(round(float(Settings.get_value(&"camera/fov_offset", 0.0))))]))
	list.add_child(_button("Camera mode: %s" % ("Chase" if int(Settings.get_value(&"camera/mode", 0)) == 0 else "Cockpit"), func() -> void:
		Settings.set_value(&"camera/mode", 1 - clampi(int(Settings.get_value(&"camera/mode", 0)), 0, 1))
		if _camera_rig != null:
			_camera_rig.set_mode(VelocityCameraRig.Mode.COCKPIT if int(Settings.get_value(&"camera/mode", 0)) == 1 else VelocityCameraRig.Mode.THIRD_PERSON)
		_refresh()))
	_slider_row(list, "Camera FOV offset", &"camera/fov_offset", -15.0, 20.0, 1.0, "%+d°", 1.0)

	# --- Interface ---
	list.add_child(_card("Interface", "Units: %s · HUD opacity %d%% · HUD scale %d%%" % [
		"km/h" if bool(Settings.get_value(&"interface/units_metric", true)) else "mph",
		int(round(float(Settings.get_value(&"interface/hud_opacity", 1.0)) * 100.0)),
		int(round(float(Settings.get_value(&"interface/hud_scale", 1.0)) * 100.0))]))
	list.add_child(_button("Units: %s" % ("km/h" if bool(Settings.get_value(&"interface/units_metric", true)) else "mph"), func() -> void:
		Settings.set_value(&"interface/units_metric", not bool(Settings.get_value(&"interface/units_metric", true)))
		_refresh()))
	_slider_row(list, "HUD opacity", &"interface/hud_opacity", 0.4, 1.0, 0.02)
	_slider_row(list, "HUD scale", &"interface/hud_scale", 0.7, 1.5, 0.05)

	list.add_child(_button("Reset all settings to defaults", func() -> void:
		Settings.reset_to_defaults()
		Settings.apply_runtime()
		_refresh()))
	list.add_child(_button("Credits", func() -> void:
		current_app = "credits"
		_refresh()))


func _app_credits(list: VBoxContainer) -> void:
	if _credits_cache.is_empty():
		var parsed: Variant = _read_json("res://data/credits.json")
		if typeof(parsed) == TYPE_DICTIONARY:
			_credits_cache = parsed.get("entries", [])
	for e: Dictionary in _credits_cache:
		var text := "%s\nAuthor: %s\nLicense: %s\nSource: %s" % [str(e.get("title", "")), str(e.get("author", "")), str(e.get("license", "")), str(e.get("source_url", ""))]
		if bool(e.get("modified", false)):
			text += "\nModified for Velocity (see data/credits.json)."
		list.add_child(_card(str(e.get("category", "asset")).to_upper(), text))
		var url := str(e.get("source_url", ""))
		if url.begins_with("http"):
			list.add_child(_button("Open " + url, func() -> void:
				if DisplayServer.get_name() != "headless":
					OS.shell_open(url)))


func _app_save(list: VBoxContainer) -> void:
	var profile: Dictionary = SaveSystem.profile
	var stats: Dictionary = profile.get("stats", {})
	list.add_child(_card("Profile", "Cash: %s credits\nActive car: %s\nOwned cars: %d" % [_format_credits(int(profile.get("cash", 0))), SaveSystem.get_active_car(), (profile.get("owned_cars", []) as Array).size()]))
	list.add_child(_card("Statistics", "Distance: %.2f km\nRaces won: %d\nTop speed: %.0f km/h\nNitro: %.1f s" % [float(stats.get("distance_km", 0.0)), int(stats.get("races_won", 0)), float(stats.get("top_speed_kph", 0.0)), float(stats.get("nitro_seconds", 0.0))]))
	list.add_child(_button("Save profile", func() -> void:
		SaveSystem.save_profile()
		_refresh()))


func _app_radio(list: VBoxContainer) -> void:
	list.add_child(_card("Radio", "No radio stations are installed in this build."))
	list.add_child(_card("Audio levels", "Music: %d%%\nEngine: %d%%\nSFX: %d%%" % [_audio_percent(&"audio/music", 0.7), _audio_percent(&"audio/engine", 0.8), _audio_percent(&"audio/sfx", 0.8)]))


func _app_menu(list: VBoxContainer) -> void:
	list.add_child(_button("Resume driving", close_phone))
	list.add_child(_button("Credits", func() -> void:
		current_app = "credits"
		_refresh()))
	list.add_child(_button("Quit to desktop", func() -> void: get_tree().quit()))


# ------------------------------------------------------------------ widgets

func _label(text: String, size_px: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 40)
	b.focus_mode = Control.FOCUS_ALL
	# Muted gunmetal / amber-gold styling (Modern Glass UI Pack textures when imported).
	b.add_theme_stylebox_override("normal", VelocityTheme.button("normal"))
	b.add_theme_stylebox_override("hover", VelocityTheme.button("hover"))
	b.add_theme_stylebox_override("pressed", VelocityTheme.button("pressed"))
	b.add_theme_stylebox_override("focus", VelocityTheme.button("focus"))
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_hover_color", GOLD)
	b.add_theme_font_size_override("font_size", 14)
	b.pressed.connect(func() -> void:
		UISounds.play("tap")
		cb.call())
	return b


func _card(title: String, body: String) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", VelocityTheme.card(10, 8))
	var v := VBoxContainer.new()
	p.add_child(v)
	v.add_child(_label(title, 14, GOLD))
	v.add_child(_label(body, 12, TEXT))
	return p


## Slider row for Velocity OS -> Settings: returns the HSlider (already styled + wired).
func _slider_row(list: VBoxContainer, title: String, key: StringName, min_v: float, max_v: float, step: float, fmt: String = "%d%%", scale: float = 100.0) -> HSlider:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var value := clampf(float(Settings.get_value(key, min_v)), min_v, max_v)
	var label := _label("%s: %s" % [title, fmt % roundf(value * scale)], 13, TEXT)
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(0, 32)
	slider.focus_mode = Control.FOCUS_ALL
	VelocityTheme.apply_slider(slider)
	slider.value_changed.connect(func(v: float) -> void:
		label.text = "%s: %s" % [title, fmt % roundf(v * scale)]
		Settings.set_value(key, v))
	row.add_child(slider)
	list.add_child(row)
	return slider


func _box(color: Color, border: Color, border_alpha: float, pad: int = 8) -> StyleBoxFlat:
	# Kept for older call sites; muted flat style shared with the HUD (VelocityTheme).
	return VelocityTheme.flat(color, Color(border.r, border.g, border.b, border_alpha), 10, pad, 1 if border_alpha > 0.0 else 0)


## 1234567 -> "1,234,567". In-game credits, never a real currency.
func _format_credits(amount: int) -> String:
	var digits := str(maxi(0, amount))
	var out := ""
	for i: int in digits.length():
		if i > 0 and (digits.length() - i) % 3 == 0:
			out += ","
		out += digits[i]
	return out


func _notify(text: String) -> void:
	if _toast == null or not is_instance_valid(_toast):
		return
	_toast.text = text
	_toast.visible = true


## Settings.get_value() takes only the key; this keeps a fallback for unset options.
func _audio_percent(key: StringName, fallback: float) -> int:
	var value: Variant = Settings.get_value(key)
	var level := fallback if value == null else float(value)
	return int(round(clampf(level, 0.0, 1.0) * 100.0))


func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _load_cars() -> Array:
	var out: Array = []
	var dir := DirAccess.open("res://data/cars")
	if dir == null:
		return out
	for file_name: String in dir.get_files():
		if file_name.ends_with(".json"):
			var d: Variant = _read_json("res://data/cars/" + file_name)
			if typeof(d) == TYPE_DICTIONARY:
				out.append(d)
	return out
