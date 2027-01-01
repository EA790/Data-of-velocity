extends Node3D
## Open world main scene: data-driven Seahill Cities map (data/world/world_map.json) with
## radius-based chunk streaming, the selected playable car with the fixed suspension and
## adaptive cockpit, the camera rig, the adaptive HUD, the Velocity OS phone (with the
## Map/GPS app routing over the A* road network) and the FpsMonitor autoload.
##
## Everything is assembled in code from data/ so the scene file stays a single node.
## Launch options (after `--`): `--car=<bram_r3_gt|valkyr_rs9|solstice_f40r>`,
## `--district=<district_id>` to spawn in another district, `--smoke` for the scripted
## headless check (car drive + ride height, phone/GPS, UI bounds, world streaming).

const SPAWN_HEIGHT := 0.25
const STREAM_WALK_STEP_M := 100.0
const STREAM_PEAK_BUDGET := 48
const WORLD_SMOKE_RESULT := "WORLD_SMOKE"

var world_map: WorldMap
var streamer: WorldStreamer
var vehicle: BaseVehicle
var camera_rig: VelocityCameraRig
var hud: VelocityHUD
var phone: VelocityOS
var spawn_district_id := "coastal_bay"
var spawn_transform := Transform3D(Basis.IDENTITY, Vector3(0.0, SPAWN_HEIGHT, 0.0))

var _environment: Environment
var _sky_material: ProceduralSkyMaterial
var _sun: DirectionalLight3D
var _gps_timer := 0.0

var _smoke := false
var _smoke_timer: Timer
var _smoke_time := 0.0
var _smoke_step := 0
var _smoke_car_pos := Vector3.ZERO
var _smoke_paused_offline := false
var _smoke_ride_ok: Dictionary = {}
var _smoke_world_ok: Dictionary = {}


func _ready() -> void:
	_smoke = "--smoke" in OS.get_cmdline_user_args()
	_build_environment()

	world_map = WorldMap.new()
	var loaded := world_map.load_map()
	for problem: String in world_map.get_problems():
		push_warning("world_map: " + problem)
	if not loaded:
		push_error("world_map: no usable districts in %s" % WorldMap.DEFAULT_PATH)

	streamer = WorldStreamer.new()
	streamer.name = "WorldStreamer"
	add_child(streamer)
	streamer.setup(world_map)
	streamer.set_mood_targets(_environment, _sky_material, _sun)

	spawn_district_id = _requested_district_id()
	if world_map.get_district(spawn_district_id).is_empty():
		spawn_district_id = str(world_map.get_district_ids()[0]) if not world_map.get_district_ids().is_empty() else ""
	spawn_transform = Transform3D(Basis.IDENTITY, world_map.get_spawn_position(spawn_district_id) + Vector3(0.0, SPAWN_HEIGHT, 0.0))

	_spawn_vehicle(_requested_car_id())

	camera_rig = VelocityCameraRig.new()
	camera_rig.name = "VelocityCameraRig"
	add_child(camera_rig)
	camera_rig.attach(vehicle)

	hud = VelocityHUD.new()
	hud.name = "VelocityHUD"
	add_child(hud)
	hud.bind(vehicle, camera_rig)

	phone = VelocityOS.new()
	phone.name = "VelocityOS"
	add_child(phone)
	phone.bind(_active_vehicle, camera_rig)
	phone.set_world_map(world_map)
	phone.phone_closed.connect(_on_phone_closed)

	streamer.follow(vehicle)
	streamer.settle(vehicle.global_position)

	GraphicsConfig.apply()
	if _smoke:
		_smoke_timer = Timer.new()
		_smoke_timer.name = "SmokeTimer"
		_smoke_timer.process_mode = Node.PROCESS_MODE_ALWAYS
		_smoke_timer.wait_time = 0.05
		_smoke_timer.ignore_time_scale = true
		_smoke_timer.timeout.connect(_smoke_tick.bind(0.05))
		add_child(_smoke_timer)
		_smoke_timer.start()
		print("SMOKE_READY car=%s glb=%s cockpit=%s district=%s chunks=%d" % [
			vehicle.car_id, str(vehicle.car_data.get("model", {}).get("glb_path", "")), vehicle.get_cockpit_id(),
			spawn_district_id, streamer.get_loaded_count()])


func _active_vehicle() -> BaseVehicle:
	return vehicle


## `-- --car=<car_id>` spawns a specific car for a run without touching the save profile.
func _requested_car_id() -> String:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--car="):
			return arg.trim_prefix("--car=")
	return SaveSystem.get_active_car()


## `-- --district=<id>` spawns in another district (default: Coastal Bay).
func _requested_district_id() -> String:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--district="):
			return arg.trim_prefix("--district=")
	return "coastal_bay"


func _on_phone_closed() -> void:
	Input.action_release("accelerate")
	Input.action_release("brake_reverse")
	Input.action_release("steer_left")
	Input.action_release("steer_right")
	Input.action_release("nitro")


func _spawn_vehicle(car_id: String) -> void:
	var path := "res://data/cars/%s.json" % car_id if car_id != "" else ""
	if path == "" or not FileAccess.file_exists(path):
		path = "res://data/cars/bram_r3_gt.json"
	if vehicle != null and is_instance_valid(vehicle):
		remove_child(vehicle)
		vehicle.queue_free()
	vehicle = BaseVehicle.new()
	vehicle.name = "PlayerCar"
	vehicle.car_data_path = path
	add_child(vehicle)
	vehicle.spawn_at(spawn_transform)
	if not vehicle.reset_performed.is_connected(_on_vehicle_reset):
		vehicle.reset_performed.connect(_on_vehicle_reset)


func _on_vehicle_reset() -> void:
	vehicle.reset_to(spawn_transform)


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	_sky_material = ProceduralSkyMaterial.new()
	_sky_material.sun_angle_max = 12.0
	sky.sky_material = _sky_material
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_density = 0.0008
	_environment = env
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	we.add_to_group("world_environment")
	add_child(we)

	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	_sun.rotation_degrees = Vector3(-38.0, -40.0, 0.0)
	_sun.light_energy = 1.25
	_sun.shadow_enabled = true
	_sun.add_to_group("sun_light")
	add_child(_sun)


func _process(delta: float) -> void:
	if not _smoke or hud == null or phone == null:
		_gps_timer -= delta
		if _gps_timer <= 0.0:
			_gps_timer = 0.25
			_update_gps_prompt()


## HUD GPS prompt: destination, route length/ETA and an off-route hint.
func _update_gps_prompt() -> void:
	if hud == null or phone == null or world_map == null or vehicle == null or not is_instance_valid(vehicle):
		return
	var target := phone.get_gps_target_id()
	var route: Dictionary = phone.get_gps_route()
	if target == "" or route.is_empty() or not bool(route.get("ok", false)):
		hud.set_gps_text("")
		return
	var here := world_map.nearest_district(vehicle.global_position)
	if target == here:
		hud.set_gps_text("")
		return
	var pts: PackedVector3Array = route.get("points", PackedVector3Array())
	var off_track := world_map.distance_to_route(vehicle.global_position, pts)
	var km := float(route.get("distance_m", 0.0)) / 1000.0
	var mins := maxi(1, int(round(float(route.get("eta_s", 0.0)) / 60.0)))
	var target_name := str(world_map.get_district(target).get("name", target))
	var text := "GPS → %s · %.1f km · %d min" % [target_name, km, mins]
	if off_track > 40.0:
		text += " · rejoin road (%.0f m)" % off_track
	hud.set_gps_text(text)


## GPS prompt currently shown on the HUD ("" when no route is active).
func get_gps_prompt() -> String:
	return hud.get_gps_text() if hud != null else ""


# --- smoke: ride checks (same contract as the Milestone 1 test track) -----------------

func _smoke_print_ride(tag: String) -> void:
	var bottoms := vehicle.get_wheel_bottom_ys()
	# Wheel contact patches must stay on the ground in every state. The body may squat a
	# little under aero downforce while at speed, so its strict rest-height check only
	# applies when the car is stationary.
	var body_dy := vehicle.global_position.y - vehicle.get_expected_rest_height()
	var ok := vehicle.wheels_in_contact() == 4
	if tag != "driving":
		ok = ok and absf(body_dy) <= 0.03
	var txt := ""
	for y: float in bottoms:
		txt += "%.3f " % y
		ok = ok and absf(y) <= 0.03
	_smoke_ride_ok[tag] = ok
	var sus := vehicle.get_suspension_summary()
	print("SMOKE_RIDE %s body_y=%.3f rest_delta=%.3f wheel_bottom=[%s] contact=%d sag=%.3f travel=%.3f k=%.1f c=%.2f/%.2f clearance=%.2f ok=%s" % [
		tag, vehicle.global_position.y, body_dy, txt.strip_edges(), vehicle.wheels_in_contact(),
		float(sus["sag"]), float(sus["travel"]), float(sus["stiffness"]), float(sus["damping_compression"]),
		float(sus["damping_relaxation"]), float(sus["clearance"]), str(ok)])


func _smoke_tick(delta: float) -> void:
	_smoke_time += delta
	match _smoke_step:
		0:
			if _smoke_time >= 0.5:
				_smoke_print_ride("rest")
				Input.action_press("accelerate")
				print("SMOKE_STEP accelerate t=%.2f" % _smoke_time)
				_smoke_step = 1
		1:
			if _smoke_time >= 5.0:
				Input.action_press("nitro")
				_smoke_step = 2
		2:
			if _smoke_time >= 6.0:
				Input.action_release("nitro")
				_smoke_step = 3
		3:
			if _smoke_time >= 8.0:
				Input.action_press("steer_left")
				_smoke_step = 4
		4:
			if _smoke_time >= 9.0:
				Input.action_release("steer_left")
				_smoke_car_pos = vehicle.global_position
				print("SMOKE_TELEMETRY t=9.0 speed=%.1f kph gear=%d rpm=%.0f nitro=%.2f pos=(%.1f, %.1f, %.1f) district=%s chunks=%d contact=%d skid=%.2f cam=%s" % [
					vehicle.get_speed_kph(), vehicle.get_gear(), vehicle.get_engine_rpm(), vehicle.get_nitro_fraction(),
					_smoke_car_pos.x, _smoke_car_pos.y, _smoke_car_pos.z, world_map.nearest_district(_smoke_car_pos),
					streamer.get_loaded_count(), vehicle.wheels_in_contact(), vehicle.get_skid_fraction(), camera_rig.get_mode_name()])
				_smoke_print_ride("driving")
				_smoke_step = 5
		5:
			if _smoke_time >= 10.0:
				Input.action_press("camera_toggle")
				_smoke_step = 6
		6:
			if _smoke_time >= 10.2:
				Input.action_release("camera_toggle")
				print("SMOKE_CAMERA mode=%s interior_visible=%s cockpit=%s glass_overrides=%d" % [camera_rig.get_mode_name(), str(vehicle.is_interior_visible()), vehicle.get_cockpit_id(), AdaptiveCockpit.glass_override_count(vehicle.car_model)])
				_smoke_step = 7
		7:
			if _smoke_time >= 11.0:
				phone.toggle_phone()
				_smoke_step = 8
		8:
			if _smoke_time >= 11.2:
				_smoke_paused_offline = get_tree().paused
				phone._on_unlock()
				phone._on_app_pressed("map")
				var here := world_map.nearest_district(vehicle.global_position)
				var target := "ironworks" if here != "ironworks" else "touge_peaks"
				var target_set: bool = phone.set_gps_target(target)
				var route: Dictionary = phone.get_gps_route()
				var route_ok: bool = target_set and bool(route.get("ok", false))
				_smoke_world_ok["map_app"] = route_ok and phone.current_app == "map"
				print("SMOKE_PHONE open=%s paused=%s online=%s paused_offline=%s" % [str(phone.is_open), str(get_tree().paused), str(NetworkManager.is_online_session()), str(_smoke_paused_offline)])
				print("SMOKE_PHONE map_screen=%s here=%s target=%s route_ok=%s distance_m=%.0f eta_s=%.0f via=%s" % [
					str(phone.current_app), here, phone.get_gps_target_id(), str(route_ok),
					float(route.get("distance_m", 0.0)), float(route.get("eta_s", 0.0)), ">".join(PackedStringArray(route.get("via", [])))])
				phone.current_app = "credits"
				phone._refresh()
				print("SMOKE_PHONE credits_screen=%s credits_loaded=%s entries=%d" % [str(phone.current_app), str(not phone._credits_cache.is_empty()), phone._credits_cache.size()])
				_smoke_step = 9
		9:
			if _smoke_time >= 12.5:
				_run_ui_bounds_check()
				phone.close_phone()
				Input.action_release("accelerate")
				print("SMOKE_PHONE closed open=%s paused=%s" % [str(phone.is_open), str(get_tree().paused)])
				_smoke_step = 10
		10:
			if _smoke_time >= 12.9:
				Input.action_press("camera_toggle")
				_smoke_step = 11
		11:
			if _smoke_time >= 13.1:
				Input.action_release("camera_toggle")
				print("SMOKE_CAMERA_BACK mode=%s interior_visible=%s cockpit_visible=%s glass_overrides=%d" % [
					camera_rig.get_mode_name(), str(vehicle.is_interior_visible()), str(vehicle.is_cockpit_visible()), AdaptiveCockpit.glass_override_count(vehicle.car_model)])
				_smoke_step = 12
		12:
			if _smoke_time >= 14.0:
				var moved := vehicle.global_position.distance_to(_smoke_car_pos)
				print("SMOKE_RESULT moving_after_phone=%s moved=%.2f pos=(%.1f, %.1f, %.1f) speed=%.1f" % [
					str(moved > 0.2), moved, vehicle.global_position.x, vehicle.global_position.y, vehicle.global_position.z, vehicle.get_speed_kph()])
				_smoke_print_ride("stopped")
				print("SMOKE_RIDE_OK rest=%s driving=%s stopped=%s" % [str(_smoke_ride_ok.get("rest", false)), str(_smoke_ride_ok.get("driving", false)), str(_smoke_ride_ok.get("stopped", false))])
				_update_gps_prompt()
				_smoke_world_ok["gps_prompt"] = get_gps_prompt().begins_with("GPS →")
				print("SMOKE_HUD gps_prompt=%s" % get_gps_prompt())
				_run_world_checks()
				var ride_ok: bool = bool(_smoke_ride_ok.get("rest", false)) and bool(_smoke_ride_ok.get("driving", false)) and bool(_smoke_ride_ok.get("stopped", false))
				var keys := _smoke_world_ok.keys()
				keys.sort()
				var all_ok := ride_ok
				var parts := PackedStringArray()
				for k: Variant in keys:
					all_ok = all_ok and bool(_smoke_world_ok[k])
					parts.append("%s=%s" % [str(k), str(_smoke_world_ok[k])])
				print("WORLD_SMOKE ui=%s gps_prompt=%s gps_routes=%s streaming=%s districts=%s map_app=%s world_map=%s" % [
					str(_smoke_world_ok.get("ui", false)), str(_smoke_world_ok.get("gps_prompt", false)), str(_smoke_world_ok.get("gps_routes", false)),
					str(_smoke_world_ok.get("streaming", false)), str(_smoke_world_ok.get("districts", false)), str(_smoke_world_ok.get("map_app", false)),
					str(_smoke_world_ok.get("world_map", false))])
				_smoke_step = 13
				if all_ok:
					print("SMOKE_OK")
					get_tree().quit(0)
				else:
					print("SMOKE_FAILED %s" % " ".join(parts))
					get_tree().quit(1)


# --- smoke: UI bounds -----------------------------------------------------------------

func _rect_inside(r: Rect2, size: Vector2, margin: float = 0.5) -> bool:
	return r.position.x >= -margin and r.position.y >= -margin and r.end.x <= size.x + margin and r.end.y <= size.y + margin


func _bounds_ok(rects: Array[Rect2], size: Vector2) -> bool:
	for r: Rect2 in rects:
		if not _rect_inside(r, size):
			return false
	return true


func _worst_rect(rects: Array[Rect2], size: Vector2) -> String:
	for r: Rect2 in rects:
		if not _rect_inside(r, size):
			return str(r)
	return "none"


func _run_ui_bounds_check() -> void:
	var vp_size := get_viewport().get_visible_rect().size
	var hud_now := hud.get_screen_bounds()
	var phone_now := phone.get_screen_bounds()
	var now_ok := not hud_now.is_empty() and not phone_now.is_empty() and _bounds_ok(hud_now, vp_size) and _bounds_ok(phone_now, vp_size)
	# Also lay the HUD and phone out against a small landscape phone (800x360) without resizing
	# the window, then restore the live layout.
	var small := Vector2(800.0, 360.0)
	hud._layout(small)
	phone._layout_phone(small)
	var hud_small := hud.get_screen_bounds()
	var phone_small := phone.get_screen_bounds()
	var small_ok := not hud_small.is_empty() and not phone_small.is_empty() and _bounds_ok(hud_small, small) and _bounds_ok(phone_small, small)
	var worst_small := _worst_rect(hud_small, small)
	if worst_small == "none":
		worst_small = _worst_rect(phone_small, small)
	hud._layout()
	phone._layout_phone()
	# Touch layout present (buttons are only shown on touch platforms, checked when visible).
	var touch_visible: bool = hud._touch_layer != null and hud._touch_layer.visible
	_smoke_world_ok["ui"] = now_ok and small_ok
	print("SMOKE_UI viewport=%dx%d hud_rects=%d phone_rects=%d now_ok=%s small=800x360 small_hud_rects=%d small_phone_rects=%d small_ok=%s worst_small=%s touch_controls_visible=%s hud_scale=%.2f" % [
		int(vp_size.x), int(vp_size.y), hud_now.size(), phone_now.size(), str(now_ok), hud_small.size(), phone_small.size(), str(small_ok), worst_small, str(touch_visible), float(hud._root.scale.x)])


# --- smoke: world map, GPS routes, chunk streaming ------------------------------------

func _run_world_checks() -> void:
	var ids := world_map.get_district_ids()
	print("WORLD_MAP districts=%d connectors=%d problems=%d future_slots=%d version=%d name=%s" % [
		ids.size(), world_map.get_connectors().size(), world_map.get_problems().size(), world_map.get_future_slots().size(),
		int(world_map.data.get("version", 0)), str(world_map.data.get("name", ""))])
	_smoke_world_ok["world_map"] = ids.size() == 6 and world_map.get_problems().is_empty() and world_map.get_future_slots().size() == 4

	# GPS: A* routes from the start district to every other district, and a cross route.
	var gps_ok := true
	var start_id := "coastal_bay"
	for id: String in ids:
		var r := world_map.find_route(start_id, id)
		var ok: bool = bool(r.get("ok", false)) and (r.get("via", []) as Array).size() >= 1
		if id != start_id:
			ok = ok and float(r.get("distance_m", 0.0)) > 0.0 and float(r.get("eta_s", 0.0)) > 0.0 and (r.get("via", []) as Array).size() >= 2
		else:
			ok = ok and float(r.get("distance_m", 0.0)) == 0.0
		gps_ok = gps_ok and ok
		print("WORLD_GPS from=%s to=%s ok=%s distance_m=%.0f eta_s=%.0f points=%d via=%s" % [
			start_id, id, str(ok), float(r.get("distance_m", 0.0)), float(r.get("eta_s", 0.0)),
			(r.get("points", PackedVector3Array()) as PackedVector3Array).size(), ">".join(PackedStringArray(r.get("via", [])))])
	var cross := world_map.find_route("ironworks", "touge_peaks")
	var cross_ok: bool = bool(cross.get("ok", false)) and float(cross.get("distance_m", 0.0)) > 0.0
	gps_ok = gps_ok and cross_ok
	print("WORLD_GPS from=ironworks to=touge_peaks ok=%s distance_m=%.0f eta_s=%.0f points=%d via=%s" % [
		str(cross_ok), float(cross.get("distance_m", 0.0)), float(cross.get("eta_s", 0.0)),
		(cross.get("points", PackedVector3Array()) as PackedVector3Array).size(), ">".join(PackedStringArray(cross.get("via", [])))])
	# A car sitting on the route must read ~0 m from it; a point far away must read far.
	var probe := world_map.get_spawn_position("ironworks")
	gps_ok = gps_ok and world_map.distance_to_route(probe, cross.get("points", PackedVector3Array())) <= 1.0
	_smoke_world_ok["gps_routes"] = gps_ok

	# Streaming: suspend vehicle follow so the smoke can move the focus along the road network.
	var tracked_before := streamer.tracked
	streamer.tracked = null

	# 1) Each district centre streams exactly its own 4x4 chunk grid.
	var districts_ok := true
	for id: String in ids:
		streamer.force_unload_all()
		streamer.settle(world_map.get_world_offset(id))
		var by_d: Dictionary = streamer.get_loaded_by_district()
		var own := int(by_d.get(id, 0))
		var others := streamer.get_loaded_count() - own
		# A 5x5 grid is 25 chunks; with a 420 m load radius the centre keeps the inner
		# 13+ chunks live (corner chunks stream in on demand), and nothing from another district.
		var ok: bool = own >= 13 and own <= 25 and others == 0 and streamer.current_district_id == id
		districts_ok = districts_ok and ok
		print("WORLD_DISTRICT id=%s chunks=%d other_district_chunks=%d mood=%s time=%s total=%d ok=%s" % [
			id, own, others, str(streamer.get_current_mood().get("sky_preset", "")), str(streamer.get_current_mood().get("time_of_day", "")), streamer.get_total_chunks(), str(ok)])
	_smoke_world_ok["districts"] = districts_ok

	# 2) Walk every GPS route from Coastal Bay in 100 m steps, settling the streamer at each
	#    step: the chunk under the focus must always load, the loaded set must stay bounded
	#    and everything must unload far away from the world.
	streamer.force_unload_all()
	var peak := 0
	var loads_before := int(streamer.get_stats()["loads"])
	var unloads_before := int(streamer.get_stats()["unloads"])
	var routes_ok := true
	var far := Vector3(9000.0, 0.0, 9000.0)
	for id: String in ids:
		if id == start_id:
			continue
		var r := world_map.find_route(start_id, id)
		var pts: PackedVector3Array = r.get("points", PackedVector3Array())
		if not bool(r.get("ok", false)) or pts.size() < 2:
			routes_ok = false
			print("WORLD_STREAM route=%s>%s steps=0 min_loaded=0 max_loaded=0 at_dest=0 after_far=%d route_peak=0 ok=false" % [start_id, id, streamer.get_loaded_count()])
			continue
		var steps := 0
		var min_loaded := 9999
		var max_loaded := 0
		var route_peak := 0
		var ok_route: bool = bool(r.get("ok", false)) and pts.size() >= 2
		var prev := pts[0]
		streamer.settle(prev)
		for i: int in range(pts.size()):
			var a := pts[i]
			var seg_len := prev.distance_to(a) if i > 0 else 0.0
			var count := maxi(1, int(ceil(seg_len / STREAM_WALK_STEP_M)))
			for k: int in range(1 if i == 0 else count + 1):
				var p := a if i == 0 else prev.lerp(a, float(k) / float(count))
				streamer.settle(p)
				var c := streamer.get_loaded_count()
				steps += 1
				min_loaded = mini(min_loaded, c)
				max_loaded = maxi(max_loaded, c)
				route_peak = maxi(route_peak, streamer.get_peak_loaded())
				if c <= 0 or c > STREAM_PEAK_BUDGET:
					ok_route = false
			prev = a
		# Arrive at the destination, then leave the world: every chunk must unload.
		streamer.settle(world_map.get_world_offset(id))
		var at_dest := streamer.get_loaded_count()
		var at_dest_ok: bool = at_dest >= 13 and at_dest <= 25 and streamer.get_loaded_by_district().size() == 1 and streamer.get_loaded_by_district().has(id)
		streamer.settle(far)
		var after_far := streamer.get_loaded_count()
		peak = maxi(peak, route_peak)
		var ok: bool = ok_route and at_dest_ok and after_far == 0
		routes_ok = routes_ok and ok
		print("WORLD_STREAM route=%s>%s steps=%d min_loaded=%d max_loaded=%d at_dest=%d after_far=%d route_peak=%d ok=%s" % [
			start_id, id, steps, min_loaded, max_loaded, at_dest, after_far, route_peak, str(ok)])
	var stats := streamer.get_stats()
	var loads_delta := int(stats["loads"]) - loads_before
	var unloads_delta := int(stats["unloads"]) - unloads_before
	var bounded: bool = peak <= STREAM_PEAK_BUDGET and int(stats["peak_loaded"]) <= STREAM_PEAK_BUDGET
	var balanced: bool = (loads_delta - unloads_delta) == streamer.get_loaded_count()
	# 3) Hand the focus back to the car and stream around it.
	streamer.tracked = tracked_before
	streamer.settle(vehicle.global_position)
	var car_chunks := streamer.get_loaded_count()
	var car_district := streamer.current_district_id
	var expected_car_district := world_map.nearest_district(vehicle.global_position)
	var car_ok: bool = car_chunks >= 4 and car_district == expected_car_district
	var streaming_ok: bool = routes_ok and bounded and balanced and car_ok and int(stats["mood_changes"]) >= ids.size()
	_smoke_world_ok["streaming"] = streaming_ok
	print("WORLD_STREAM_OK routes=%s peak_loaded=%d budget=%d total_chunks=%d loads=%d unloads=%d balanced=%s mood_changes=%d car_chunks=%d car_district=%s expected=%s car_ok=%s ok=%s" % [
		str(routes_ok), peak, STREAM_PEAK_BUDGET, streamer.get_total_chunks(), loads_delta, unloads_delta, str(balanced),
		int(stats["mood_changes"]), car_chunks, car_district, expected_car_district, str(car_ok), str(streaming_ok)])
	print("WORLD_STATS %s" % JSON.stringify(stats))
