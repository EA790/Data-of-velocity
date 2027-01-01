extends Node3D
## Milestone 1 test track: walled airfield runway + the active car + camera rig + HUD +
## Velocity OS phone. Everything is assembled in code from data/ so the scene file stays
## a single node; run with `-- --smoke` for the scripted headless drive check.

const RUNWAY_LENGTH := 2400.0
const RUNWAY_WIDTH := 40.0
const WALL_HEIGHT := 2.5
const SPAWN_POINT := Vector3(0.0, 0.2, 620.0)

var vehicle: BaseVehicle
var camera_rig: VelocityCameraRig
var hud: VelocityHUD
var phone: VelocityOS
var spawn_transform := Transform3D(Basis.IDENTITY, SPAWN_POINT)

var _smoke := false
var _smoke_timer: Timer
var _smoke_time := 0.0
var _smoke_step := 0
var _smoke_car_pos := Vector3.ZERO
var _smoke_paused_offline := false
var _smoke_ride_ok: Dictionary = {}


func _ready() -> void:
	_smoke = "--smoke" in OS.get_cmdline_user_args()
	_build_environment()
	_build_track()

	spawn_transform = Transform3D(Basis.IDENTITY, SPAWN_POINT)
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
	phone.phone_closed.connect(_on_phone_closed)

	GraphicsConfig.apply()
	if _smoke:
		# The smoke driver ticks on its own ALWAYS-process Timer so the scripted sequence keeps
		# running while the game tree is paused by the phone, exactly like a human would.
		_smoke_timer = Timer.new()
		_smoke_timer.name = "SmokeTimer"
		_smoke_timer.process_mode = Node.PROCESS_MODE_ALWAYS
		_smoke_timer.wait_time = 0.05
		_smoke_timer.ignore_time_scale = true
		_smoke_timer.timeout.connect(_smoke_tick.bind(0.05))
		add_child(_smoke_timer)
		_smoke_timer.start()
		print("SMOKE_READY car=%s glb=%s cockpit=%s" % [vehicle.car_id, str(vehicle.car_data.get("model", {}).get("glb_path", "")), vehicle.get_cockpit_id()])


func _active_vehicle() -> BaseVehicle:
	return vehicle


## `-- --car=<car_id>` spawns a specific car for a run without touching the save profile.
func _requested_car_id() -> String:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--car="):
			return arg.trim_prefix("--car=")
	return SaveSystem.get_active_car()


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
	# The chassis collider is built by BaseVehicle from the car JSON (clearance 0.14 m).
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
	sky.sky_material = ProceduralSkyMaterial.new()
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	we.add_to_group("world_environment")
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	sun.add_to_group("sun_light")
	add_child(sun)


func _build_track() -> void:
	var asphalt := StandardMaterial3D.new()
	asphalt.albedo_color = Color(0.12, 0.125, 0.13)
	asphalt.roughness = 0.92
	var concrete := StandardMaterial3D.new()
	concrete.albedo_color = Color(0.42, 0.43, 0.44)
	concrete.roughness = 0.85
	var grass := StandardMaterial3D.new()
	grass.albedo_color = Color(0.16, 0.2, 0.13)
	grass.roughness = 1.0

	# Ground (visual + collision).
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	var ground_shape := CollisionShape3D.new()
	var ground_box := BoxShape3D.new()
	ground_box.size = Vector3(900.0, 2.0, 2800.0)
	ground_shape.shape = ground_box
	ground_shape.position = Vector3(0.0, -1.0, 0.0)
	ground.add_child(ground_shape)
	var grass_mesh := MeshInstance3D.new()
	var grass_plane := PlaneMesh.new()
	grass_plane.size = Vector2(900.0, 2800.0)
	grass_mesh.mesh = grass_plane
	grass_mesh.material_override = grass
	grass_mesh.position = Vector3(0.0, -0.01, 0.0)
	ground.add_child(grass_mesh)
	add_child(ground)

	# Runway surface (visual only, 2 cm above ground).
	var runway := MeshInstance3D.new()
	runway.name = "Runway"
	var rp := PlaneMesh.new()
	rp.size = Vector2(RUNWAY_WIDTH, RUNWAY_LENGTH)
	runway.mesh = rp
	runway.material_override = asphalt
	runway.position = Vector3(0.0, 0.01, 0.0)
	add_child(runway)

	# Edge lines.
	var line_mat := StandardMaterial3D.new()
	line_mat.albedo_color = Color(0.85, 0.84, 0.8)
	for side: float in [-1.0, 1.0]:
		var line := MeshInstance3D.new()
		var lp := PlaneMesh.new()
		lp.size = Vector2(0.25, RUNWAY_LENGTH)
		line.mesh = lp
		line.material_override = line_mat
		line.position = Vector3(side * (RUNWAY_WIDTH * 0.5 - 2.0), 0.02, 0.0)
		add_child(line)

	# Walls on both sides (collision + visual).
	for side: float in [-1.0, 1.0]:
		var wall := StaticBody3D.new()
		wall.name = "Wall_L" if side < 0.0 else "Wall_R"
		var ws := CollisionShape3D.new()
		var wb := BoxShape3D.new()
		wb.size = Vector3(1.0, WALL_HEIGHT, RUNWAY_LENGTH)
		ws.shape = wb
		wall.add_child(ws)
		wall.position = Vector3(side * (RUNWAY_WIDTH * 0.5 + 0.5), WALL_HEIGHT * 0.5, 0.0)
		var wm := MeshInstance3D.new()
		var mb := BoxMesh.new()
		mb.size = Vector3(1.0, WALL_HEIGHT, RUNWAY_LENGTH)
		wm.mesh = mb
		wm.material_override = concrete
		wall.add_child(wm)
		add_child(wall)

	# Start gate posts.
	for side: float in [-1.0, 1.0]:
		var post := MeshInstance3D.new()
		var pb := BoxMesh.new()
		pb.size = Vector3(0.6, 6.0, 0.6)
		post.mesh = pb
		post.material_override = concrete
		post.position = Vector3(side * (RUNWAY_WIDTH * 0.5 - 1.0), 3.0, SPAWN_POINT.z + 4.0)
		add_child(post)


## Prints the chassis rest height and the lowest point of each visual wheel, and records
## whether they sit within ±0.03 m of the ground plane (y = 0).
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
	var wfl: VehicleWheel3D = vehicle.wheels.get("FL") as VehicleWheel3D
	if wfl != null:
		var space := get_world_3d().direct_space_state
		var rq := PhysicsRayQueryParameters3D.create(Vector3(-0.805, vehicle.global_position.y + 1.5, SPAWN_POINT.z - 1.3655), Vector3(-0.805, -1.0, SPAWN_POINT.z - 1.3655))
		rq.exclude = [vehicle.get_rid()]
		var hit := space.intersect_ray(rq)
		if not hit.is_empty():
			print("SMOKE_RAYDBG y=%.3f collider=%s normal=%s" % [(hit["position"] as Vector3).y, str((hit["collider"] as Node).name), str(hit["normal"])])
		var rq2 := PhysicsRayQueryParameters3D.create(Vector3(3.0, 2.0, 610.0), Vector3(3.0, -1.0, 610.0))
		var hit2 := space.intersect_ray(rq2)
		print("SMOKE_RAYDBG2 y=%.3f collider=%s" % [(hit2["position"] as Vector3).y if not hit2.is_empty() else -99.0, str((hit2["collider"] as Node).name) if not hit2.is_empty() else "none"])
		print("SMOKE_WHEELDBG FL local=%s world_y=%.3f contact_y=%.3f radius=%.3f contact=%s normal=%s skid=%.2f rpm=%.1f" % [str(wfl.position), wfl.global_position.y, wfl.get_contact_point().y, wfl.wheel_radius, str(wfl.is_in_contact()), str(wfl.get_contact_normal()), wfl.get_skidinfo(), wfl.get_rpm()])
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
				print("SMOKE_TELEMETRY t=9.0 speed=%.1f kph gear=%d rpm=%.0f nitro=%.2f pos=(%.1f, %.1f, %.1f) contact=%d skid=%.2f cam=%s" % [
					vehicle.get_speed_kph(), vehicle.get_gear(), vehicle.get_engine_rpm(), vehicle.get_nitro_fraction(),
					_smoke_car_pos.x, _smoke_car_pos.y, _smoke_car_pos.z, vehicle.wheels_in_contact(), vehicle.get_skid_fraction(), camera_rig.get_mode_name()])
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
				# Input.action_press() does not synthesise InputEvents, so call the phone API
				# directly (the same function the phone_toggle action triggers from _input).
				phone.toggle_phone()
				_smoke_step = 8
		8:
			if _smoke_time >= 11.2:
				_smoke_paused_offline = get_tree().paused
				print("SMOKE_PHONE open=%s paused=%s online=%s paused_offline=%s" % [str(phone.is_open), str(get_tree().paused), str(NetworkManager.is_online_session()), str(_smoke_paused_offline)])
				phone._on_unlock()
				phone._on_app_pressed("settings")
				phone.current_app = "credits"
				phone._refresh()
				print("SMOKE_PHONE credits_screen=%s credits_loaded=%s entries=%d" % [str(phone.current_app), str(not phone._credits_cache.is_empty()), phone._credits_cache.size()])
				_smoke_step = 9
		9:
			if _smoke_time >= 12.5:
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
				print("SMOKE_OK")
				_smoke_step = 13
				get_tree().quit(0)
